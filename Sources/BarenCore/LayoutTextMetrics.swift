import BarenParagraph

// Scale the bounded printable-ASCII profile once per selected size. Line
// layout needs glyph height and depth as well as the horizontal advance.
struct ScaledTextFace: Sendable, Equatable {
    let font: BarenFontFace
    struct Glyph: Equatable {
        let width: Int64
        let height: Int64
        let depth: Int64
    }
    let size: Int64
    let space: Int64
    let quad: Int64
    let extraSpace: Int64
    let spaceStretch: Int64
    let spaceShrink: Int64
    let glyphs: [Glyph?]

    init(_ metrics: TeXFontMetrics, size: Int64, font: BarenFontFace = .regular) {
        self.font = font
        self.size = size
        let glue = metrics.interwordGlue(at: size)
        self.quad = metrics.quad(at: size) ?? 0
        self.extraSpace = metrics.extraSpace(at: size) ?? 0
        self.space = glue?.space ?? 0
        self.spaceStretch = glue?.stretch ?? 0
        self.spaceShrink = glue?.shrink ?? 0
        self.glyphs = (UInt8(32)...126).map { slot in
            guard let w = metrics.width(of: slot, at: size),
                  let h = metrics.height(of: slot, at: size),
                  let d = metrics.depth(of: slot, at: size) else { return nil }
            return Glyph(width: w, height: h, depth: d)
        }
    }
}

/// Measurements for one layout. Reusing a measured line can supply cached
/// sizes, but must not select the line's font in the destination paragraph.
struct LayoutTextMetrics: Sendable {
    fileprivate struct Key: Hashable {
        let font: BarenFontFace
        let size: Int64
    }

    struct Cache: Sendable {
        // A document may compute a different size for each token. Independent
        // line measurements must also share this budget once installed.
        private static let capacity = 32
        fileprivate private(set) var faces: [Key: ScaledTextFace] = [:]
        private var insertionOrder: [Key] = []
        var count: Int { faces.count }

        fileprivate mutating func remember(_ face: ScaledTextFace, for key: Key) {
            guard count < Self.capacity, faces[key] == nil else { return }
            insertionOrder.append(key)
            faces[key] = face
        }

        fileprivate mutating func merge(_ measured: Self) {
            // Hash iteration order must not decide which sizes survive.
            for key in measured.insertionOrder {
                if count == Self.capacity { break }
                if let face = measured.faces[key] { remember(face, for: key) }
            }
        }
    }

    let regular: TeXFontMetrics
    let profile: BarenFontProfile
    private(set) var active: ScaledTextFace
    private(set) var cache: Cache

    init(regular: TeXFontMetrics, profile: BarenFontProfile = .bundled) {
        self.regular = regular
        self.profile = profile
        let initial = ScaledTextFace(regular, size: 10 * scaledPointsPerPoint)
        active = initial
        cache = Cache()
        cache.remember(initial, for: Key(font: .regular, size: initial.size))
    }

    // A captured paragraph continues the surrounding selection. Unlike
    // a reused line, it must hand back the active face too.
    mutating func adoptSelection(from other: Self) {
        active = other.active
        cache = other.cache
    }

    mutating func replaceCache(with measured: Cache) {
        cache = measured
    }

    mutating func mergeCache(_ measured: Cache) {
        cache.merge(measured)
    }

    func metrics(for font: BarenFontFace, at size: Int64) throws -> TeXFontMetrics {
        if profile == .computerModern { return try StockTextFace.select(font, at: size).metrics }
        return try EngineJob.metrics(for: font, regular: regular)
    }

    // Measuring a possible hyphenation never changes the selected face or
    // consumes a cache slot, including when the cache is full.
    func scaled(_ font: BarenFontFace, at size: Int64) throws -> ScaledTextFace {
        if active.font == font && active.size == size { return active }
        if let cached = cache.faces[Key(font: font, size: size)] { return cached }
        return try ScaledTextFace(metrics(for: font, at: size), size: size, font: font)
    }

    // Built-in styling requests a family at a nominal size. Like a
    // family change, resolve that request through the OT1 declarations.
    // Sizes already chosen by NFSS stay on the exact selection path.
    mutating func selectFamily(_ family: BarenFontFace, at requested: Int64) throws {
        let size = profile == .computerModern && !family.hasDeclaredSize
            ? StockTextFace.canonicalSize(requested) : requested
        try selectSize(size, font: family)
    }

    mutating func selectSize(_ size: Int64, font: BarenFontFace? = nil) throws {
        guard size > 0, size < 1 << 27 else {
            throw BarenError("Font size outside the bundled TFM range")
        }
        let family = font ?? active.font
        if active.size == size && active.font == family { return }
        let key = Key(font: family, size: size)
        if let cached = cache.faces[key] { active = cached; return }
        let selected = try metrics(for: family, at: size)
        active = ScaledTextFace(selected, size: size, font: family)
        cache.remember(active, for: key)
    }

    func glyphOffsets(_ text: String, at size: Int64, font: BarenFontFace = .regular) throws -> [Int64]? {
        guard profile == .bundled, text.utf8.count > 1 else { return nil }
        let cached = active.font == font && active.size == size ? active : cache.faces[Key(font: font, size: size)]
        let fallback = try cached == nil ? metrics(for: font, at: size) : nil
        var cursor: Int64 = 0
        var offsets: [Int64] = []
        offsets.reserveCapacity(text.utf8.count)
        for slot in text.utf8 {
            guard (32...126).contains(slot),
                  let width = cached?.glyphs[Int(slot) - 32]?.width ?? fallback?.width(of: slot, at: size) else {
                throw BarenError("Missing printable-ASCII glyph position")
            }
            offsets.append(cursor)
            cursor += width
        }
        return offsets
    }

    func widthOf(_ text: String, at size: Int64, font: BarenFontFace = .regular) throws -> Int64 {
        if profile == .computerModern {
            return try StockTextFace.select(font, at: size).shape(text, at: size).width
        }
        let selected = try metrics(for: font, at: size)
        var total: Int64 = 0
        for scalar in text.unicodeScalars {
            guard scalar.value >= 32, scalar.value <= 126,
                  let width = selected.width(of: UInt8(scalar.value), at: size) else {
                let reason = "Glyph U+" + String(scalar.value, radix: 16, uppercase: true)
                    + " is outside the bundled printable ASCII font profile"
                throw BarenError(reason)
            }
            total += width
        }
        return total
    }
}
