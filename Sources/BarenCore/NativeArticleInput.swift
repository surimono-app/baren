#if !os(WASI)
import Foundation

struct NativeArticleInput {
    struct Item {
        var text: String
        let font: NativeArticleFont
        let spaceFactor: Int?
        let boundary: Int
        var isRTL: Bool { !boundary.isMultiple(of: 2) }
        var followedByDirection = false
        let actualText: Bool
    }

    struct Paragraph {
        let width, baseline, topSpacing, indent: Int64
        let indented, startsPage: Bool
        // A top-aligned minipage contributes one box to the outer list.
        var outerBaseline: Int64?
        let emergencyStretch: Int64
        let items: [Item]
    }

    // Fixed dimensions of the one-column, one-sided 10pt article profile.
    struct Sheet {
        var dimensions: [String: Int64]
        var background: String?
        init(paper: String) throws {
            let width, height, margin, top: Int64
            let physical: (String, String)
            switch paper {
            case "a4paper":
                (width, height, margin, top) = (345, 598, 53, 17)
                physical = ("210mm", "297mm")
            case "a5paper":
                (width, height, margin, top) = (276, 346, 0, 19)
                physical = ("148mm", "210mm")
            case "letterpaper":
                (width, height, margin, top) = (345, 550, 62, 16)
                physical = ("8.5in", "11in")
            default: throw BarenError("Unsupported paper size: \(paper)")
            }
            guard let w = texDimension(physical.0), let h = texDimension(physical.1) else {
                throw BarenError("Invalid article paper size")
            }
            dimensions = ["textwidth": width, "textheight": height, "oddsidemargin": margin,
                          "evensidemargin": margin, "topmargin": top, "headheight": 12,
                          "headsep": 25, "footskip": 30, "parindent": 15, "topskip": 10,
                          "parskip": 0, "hoffset": 0, "voffset": 0].mapValues { $0 * 65536 }
            dimensions["paperwidth"] = w
            dimensions["paperheight"] = h
        }
        subscript(_ name: String) -> Int64 { dimensions[name] ?? 0 }
    }

    let sheet: Sheet
    let paragraphs: [Paragraph]
    let messages: [String]

    static func read(_ data: Data) throws -> Self {
        try NativeArticleReader(data).read()
    }
}

// Use the engine's XeTeX input, TeX groups, expansion, macro arguments and
// dimension scanners. This reader interprets a small article interface. It
// neither loads package code nor redirects a normal LaTeX compilation.
private final class NativeArticleReader {
    typealias Paragraph = NativeArticleInput.Paragraph
    typealias Item = NativeArticleInput.Item
    private struct Style {
        var size: Int64 = 655360
        var baseline: Int64 = 786432
        var pendingSize: (Int64, Int64)?
        var family = "rmfamily"
        var direct: NativeTypeface?
        var actualText = false
        var directions = false
    }

    private let job: EngineJob
    private var format = TeXDefinitions()
    private var sheet: NativeArticleInput.Sheet
    private var specifiedClass = false, loadedFontspec = false, emptyStyle = false
    private var started = false, finished = false, startsPage = true
    private var style = Style()
    private var faces: [String: NativeTypeface] = [:]
    private var scopes: [(style: Style, name: String)] = []
    private var environmentNames: Set<String> = []
    private var environments: [String] = []
    private var paragraphs: [Paragraph] = []
    private var messages: [String] = []
    private var items: [Item] = []
    private var characters = ""
    private var mini: (start: Int, baseline: Int64, indent: Int64, emergency: Int64)?
    private var pendingBox: Int?
    private var horizontal = false, indent = true, ignoringSpaces = false
    private var topSpacing: Int64 = 0, pendingSkip: Int64 = 0
    // Each beginR/endR is a zero-width node. Odd intervals run right
    // to left. Even an empty pair separates two letters or spaces.
    private var boundary = 0, factor = 1000
    private var inRTL: Bool { !boundary.isMultiple(of: 2) }
    private var itemCount = 0, scalars = 0, messageBytes = 0

    init(_ data: Data) throws {
        guard data.count <= 262144 else { throw BarenError("Native article exceeds 256 KiB") }
        sheet = try .init(paper: "letterpaper")
        let project = try ProjectInputs(files: [:], byteFiles: ["article.tex": data])
        job = EngineJob(project: project, fontProfile: .computerModern, outputProduct: .events,
                        xeInput: XeTeXInputSession(), xeCharacterFormat: .latex)
    }

    func read() throws -> NativeArticleInput {
        job.io.entry = "article.tex"
        try job.installKernelConditionals()
        format = job.state.definitions
        try job.readFile(job.io.entry, isEntry: true)
        // Reserve all but 256 Ki steps of this private job. A macro
        // can also loop inside a scanner, before returning to step().
        let available = job.execution.available(before: job.inputBudget.stepLimit)
        try job.spend(max(0, available - 262_144))
        while !finished, let token = try job.raw() {
            try step(token)
        }
        try check(finished && paragraphs.contains { $0.items.contains { $0.spaceFactor == nil } },
                  "Incomplete or empty native article")
        try check(job.conditions.isEmpty, "Unclosed article conditional")
        return .init(sheet: sheet, paragraphs: paragraphs, messages: messages)
    }

    private func check(_ ok: Bool, _ reason: String) throws {
        if !ok { throw job.fail(reason) }
    }

    private func push(_ name: String) throws {
        try check(scopes.count < 64, "Too many nested native article groups")
        scopes.append((style, name))
        job.beginGroup(name.isEmpty ? .simple : .semiSimple, semi: !name.isEmpty)
    }

    private func pop(_ name: String) throws {
        try check(scopes.last?.name == name, "Unexpected end of group \(name)")
        try job.endGroup(semi: !name.isEmpty)
        style = scopes.removeLast().style
    }

    private func font() throws -> NativeArticleFont {
        guard let face = style.direct ?? faces[style.family] else {
            throw job.fail("No font declared for \(style.family)")
        }
        return .init(face: face, sizeSP: style.size)
    }

    private func append(_ text: String, font: NativeArticleFont, space: Int? = nil) throws {
        itemCount += 1
        try check(itemCount <= 8192, "Too many native article items")
        items.append(.init(text: text, font: font, spaceFactor: space,
                           boundary: boundary, actualText: style.actualText))
    }

    private func put(_ scalar: Unicode.Scalar) throws {
        try check(started, "Text before the document")
        try check(pendingBox == nil, "Text cannot follow a minipage on the same line")
        horizontal = true
        try check(scalar.value >= 32 && ![0x85, 0x2028, 0x2029].contains(scalar.value),
                  "Unexpected control or line separator")
        scalars += 1
        try check(scalars <= 65535, "Native article text limit exceeded")
        let code = XeCharacterFormat.spaceFactor(scalar.value)
        if code != 0 { factor = code > 1000 && factor < 1000 ? 1000 : code }
        let current = try font()
        let joins = items.last.map {
            $0.spaceFactor == nil && $0.font == current && $0.boundary == boundary &&
                $0.actualText == style.actualText
        } ?? false
        if !joins {
            finishCharacters()
            try append("", font: current)
        }
        characters.unicodeScalars.append(scalar)
    }

    private func finishCharacters() {
        guard !characters.isEmpty else { return }
        let last = items.count - 1
        let mapped = items[last].font.face.mapped(characters)
        items[last].text.append(mapped)
        characters.removeAll(keepingCapacity: true)
    }

    private func space(uniform: Bool = false) throws {
        // A control space can start a paragraph. Ordinary space tokens
        // (including an expanded space macro) need horizontal mode first.
        if ignoringSpaces || pendingBox != nil || (!horizontal && !uniform) { return }
        try check(started, "Space before the document")
        horizontal = true
        try append(" ", font: font(), space: uniform ? 1000 : factor)
    }

    private func unskip() {
        guard let last = items.last, last.spaceFactor != nil, last.boundary == boundary else { return }
        items.removeLast()
    }

    private func flush() throws {
        try check(!inRTL, "Unclosed right-to-left span")
        defer { horizontal = false; indent = true; factor = 1000; boundary = 0 }
        // Only the last glue is replaced by the final penalty. Earlier
        // spaces may still affect a tight line or form an empty line.
        // A direction marker after a space prevents it from being final.
        unskip()
        if let index = pendingBox {
            // The outer paragraph is broken at its own par command. A
            // size selection after the box can still change this skip.
            paragraphs[index].outerBaseline = style.baseline
            pendingBox = nil
            return
        }
        // A control space in vertical mode also inserted a real
        // paragraph indent box. That box survives even if no ink does.
        if items.isEmpty && boundary == 0 && !(horizontal && indent) {
            // A noindent command starts horizontal mode and appends
            // paragraph glue even if no line survives the following par.
            if horizontal && mini == nil && !startsPage {
                topSpacing += pendingSkip + sheet["parskip"]
                pendingSkip = 0
            }
            return
        }
        guard let width = job.state.dimensions["hsize"], width > 0 else { throw job.fail("Invalid line width") }
        try check(paragraphs.count < 128, "Too many native paragraphs")
        if let mini { try check(paragraphs.count == mini.start, "Only one paragraph per minipage") }
        paragraphs.append(.init(width: width, baseline: style.baseline,
                                topSpacing: topSpacing + pendingSkip + sheet["parskip"],
                                indent: mini?.indent ?? (indent ? sheet["parindent"] : 0),
                                indented: indent, startsPage: startsPage, outerBaseline: mini?.baseline,
                                emergencyStretch: mini?.emergency ?? 0, items: items))
        items.removeAll(keepingCapacity: false)
        startsPage = false
        topSpacing = 0
        pendingSkip = 0
    }

    private func options() throws -> String {
        try job.option().map { try job.textValue($0) } ?? ""
    }

    private func flag() throws -> Bool {
        try job.scanOptionalEquals()
        let n = try job.integer()
        try check(n == 0 || n == 1, "Expected zero or one")
        return n == 1
    }

    // The normal engine owns a different set of layout parameters.
    // Keep both scans and \the in sync with this article's registers.
    private func setRegister(_ name: String, _ value: Int64) {
        if EngineJob.glueParameterNames.contains(name) {
            job.storeGlue(.parameter(name), .init(widthSP: value), global: false)
        } else {
            job.state.dimensions[name] = value
        }
    }

    private func setSize(_ size: Int64, baseline: Int64) {
        style.size = size
        style.baseline = baseline
        style.pendingSize = nil
        setRegister("baselineskip", baseline)
        setRegister("normalbaselineskip", baseline)
    }

    // The engine's ordinary dimension scanner uses its own TFM face,
    // which need not have the same point size. Measure a simple em in
    // the selected native font and reject unmaintained internal units.
    private func length(_ input: [TeXToken], defaultPoints: Bool = false) throws -> Int64 {
        let tokens = try job.expandList(input)
        for token in tokens {
            guard let name = token.symbol.name else { continue }
            let supported = sheet.dimensions[name] != nil || [
                "hsize", "linewidth", "columnwidth", "maxdepth",
                "baselineskip", "normalbaselineskip", "lineskip"
            ].contains(name)
            try check(specifiedClass && supported, "Unsupported article dimension: \(name)")
        }
        let text = tokens.map { $0.symbol.literal ?? "?" }.joined()
            .trimmingCharacters(in: .whitespaces).lowercased()
        if defaultPoints {
            let n = text.first == "+" ? text.dropFirst() : text[...]
            if n.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 || $0 == 44 }) {
                return try job.plainDimension(job.symbolList(text + "pt", job.point))
            }
        }
        if text.hasSuffix("em") {
            let n = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces)
            try check(n.range(of: #"^[+-]?(?:[0-9]+(?:[.,][0-9]*)?|[.,][0-9]+)\z"#,
                              options: .regularExpression) != nil, "Expected a simple em dimension")
            let negative = n.first == "-"
            let magnitude = negative || n.first == "+" ? String(n.dropFirst()) : n
            let value = try job.internalUnit(magnitude, size: style.size)
            return negative ? -value : value
        }
        try check(!text.contains("em") && !text.contains("ex"),
                  "Expected a fixed article dimension or a simple em value")
        return try job.plainDimension(tokens)
    }

    private func size(allowZero: Bool = false) throws -> Int64 {
        let result = try length(job.argument(), defaultPoints: true)
        try check((allowZero ? 0 : 1)...65_536_000 ~= result, "Invalid article size or baseline")
        return result
    }

    private func setWidths(_ width: Int64) {
        for key in ["hsize", "linewidth", "columnwidth", "textwidth"] { job.state.dimensions[key] = width }
    }

    private func documentClass() throws {
        try check(!specifiedClass && scopes.isEmpty, "Expected one article class")
        let papers = ["a4paper", "a5paper", "letterpaper"]
        var selected: Set<String> = []
        for entry in try options().split(separator: ",") {
            let opt = entry.trimmingCharacters(in: .whitespaces)
            switch opt {
            case "a4paper", "a5paper", "letterpaper": selected.insert(opt)
            case "10pt", "onecolumn", "oneside": break
            default: throw job.fail("Unsupported article class option: \(opt)")
            }
        }
        try check(try job.textArg() == "article", "Expected the article class")
        // The class processes paper options in declaration order.
        sheet = try .init(paper: papers.last(where: selected.contains) ?? "letterpaper")
        for (name, value) in sheet.dimensions { setRegister(name, value) }
        setRegister("maxdepth", 5 * 65536)
        setRegister("lineskip", 65536)
        job.storeGlue(.parameter("parskip"), .init(stretch: .init(amountSP: 65536)), global: false)
        setWidths(sheet["textwidth"])
        setSize(655360, baseline: 786432)
        specifiedClass = true
    }

    private func setLength() throws {
        try check(specifiedClass && !started && scopes.isEmpty, "Set page lengths in the preamble")
        let key = try job.register(job.argument())
        try check(key == "baselineskip" || sheet.dimensions[key] != nil, "Unsupported native length: \(key)")
        let value = try length(job.argument())
        if key == "baselineskip" {
            // The normal size will be selected again at begin{document}.
            setRegister(key, value)
            return
        }
        if ["textwidth", "textheight", "paperwidth", "paperheight"].contains(key) {
            try check(value > 0, "Invalid article extent")
        }
        if ["topskip", "headheight", "headsep", "footskip"].contains(key) {
            try check(value >= 0, "Expected nonnegative article spacing")
        }
        sheet.dimensions[key] = value
        setRegister(key, value)
    }

    private func selectFont() {
        if let (size, baseline) = style.pendingSize {
            setSize(size, baseline: baseline)
        }
    }

    // Font commands have to be visible to newcommand, renewcommand
    // and the conditional scanner, even when handled by the reader.
    private func reserve(_ name: String) {
        let symbol = job.controlToken(name).symbol
        if !job.isDefined(symbol) { job.assign(symbol, .alias(symbol), global: true) }
    }

    private func declare(_ command: String) throws {
        try check(loadedFontspec, "Load fontspec before selecting a face")
        if command != "fontspec" {
            try check(!started && scopes.isEmpty, "Declare native families in the preamble")
        }
        let name: String
        switch command {
        case "setmainfont": name = "rmfamily"
        case "setsansfont": name = "sffamily"
        case "setmonofont": name = "ttfamily"
        case "fontspec": name = ""
        default:
            name = try job.register(job.argument())
            try check(!name.isEmpty && faces[name] == nil && !job.isDefined(job.controlToken(name).symbol),
                      "Font command in use")
        }
        var settings = try options()
        let family = try job.textArg()
        if let trailing = try job.option() {
            settings += (settings.isEmpty ? "" : ",") + (try job.textValue(trailing))
        }
        let face = try NativeTypeface(family, options: settings,
                                      mapPunctuation: name == "rmfamily" || name == "sffamily",
                                      typewriter: name == "ttfamily")
        if name.isEmpty {
            style.direct = face
            selectFont()
            // The fontspec command ends with an explicit ignorespaces.
            ignoringSpaces = true
        } else {
            try check(faces.count < 32, "Too many declared article fonts")
            reserve(name)
            faces[name] = face
        }
    }

    private func begin() throws {
        let name = try job.textArg()
        if name == "document" {
            try check(loadedFontspec && !started && scopes.isEmpty && faces["rmfamily"] != nil,
                      "Expected an article with fontspec and a main font")
            try check(emptyStyle, "The native article profile requires an empty page style")
            started = true
            // LaTeX starts the document at the normal size and face,
            // even after a direct font selection in the preamble.
            style.family = "rmfamily"
            style.direct = nil
            setSize(655360, baseline: 786432)
            setWidths(sheet["textwidth"])
        } else if name == "minipage" {
            try check(started && mini == nil && pendingBox == nil && items.isEmpty && boundary == 0,
                      "Only standalone minipages are supported")
            try check(try options() == "t", "Specify top alignment for the minipage")
            let width = try length(job.argument())
            try check(width > 0, "Invalid minipage width")
            try push(name)
            // LaTeX sets the sloppy paragraph parameters on entry to
            // the box. Its 3em uses this font, before a local size change.
            mini = (paragraphs.count, style.baseline, indent ? sheet["parindent"] : 0, 3 * style.size)
            setWidths(width)
            setRegister("parindent", 0)
            setRegister("parskip", 0)
            horizontal = false
            indent = true
        } else {
            try check(started && environmentNames.contains(name), "Unknown native environment \(name)")
            try push(name)
            environments.append(name)
            try job.push([job.controlToken(name)])
        }
    }

    private func end() throws {
        let name = try job.textArg()
        if name == "document" {
            try flush()
            try check(started && mini == nil && scopes.isEmpty && environments.isEmpty, "Unbalanced article")
            finished = true
        } else if name == "minipage" {
            try flush()
            try check(mini?.start == paragraphs.count - 1, "Empty or unmatched minipage")
            try pop(name)
            pendingBox = paragraphs.count - 1
            mini = nil
        } else {
            try check(environments.last == name, "Unmatched environment \(name)")
            try job.push([job.controlToken("end" + name), job.controlToken("endgroup")])
        }
    }

    private func newEnvironment() throws {
        let starred = try job.takeStar()
        let tokens = try job.argument()
        let name = try job.textValue(tokens)
        try check(!name.isEmpty && name != "document" && name != "minipage" && environmentNames.count < 128,
                  "Invalid native environment name")
        var input = starred ? job.symbolList("*", job.point) : []
        input += job.braceKeyArgument(tokens)
        try job.push(input)
        try job.defineEnvironment(renew: false)
        environmentNames.insert(name)
    }

    private func paperHook() throws {
        let key = try job.textArg()
        try check(!started && key == "shipout/background" && sheet.background == nil,
                  "Expected one background paper size hook")
        let tokens = try job.argument()
        job.inputContext.suspend(&job.frames, at: job.point)
        defer { job.point = job.inputContext.resume(&job.frames) }
        try job.push(tokens)
        try check(try job.nonspace("put").symbol.name == "put", "Expected put")
        for c in ["(", "0", ",", "0", ")"] {
            try check(try job.nonspace("position").symbol.literal == c, "Expected the paper origin")
        }
        let inner = try job.argument()
        guard let first = inner.firstIndex(where: { $0.symbol.category != 10 }),
              let last = inner.lastIndex(where: { $0.symbol.category != 10 }) else {
            throw job.fail("Expected a paper special")
        }
        let body = Array(inner[first...last])
        try check(body.count >= 4 && body[0].symbol.name == "special" && body[1].symbol.category == 1 &&
                  body.last?.symbol.category == 2, "Expected a paper special")
        let value = try job.textValue(Array(body.dropFirst(2).dropLast()))
        let length = #"[0-9]{1,5}(\.[0-9]{1,6})?(mm|cm|in|pt|bp)"#
        let pattern = #"^papersize="# + length + "," + length + #"\z"#
        try check(value.range(of: pattern, options: .regularExpression) != nil, "Invalid paper special")
        while let tail = try job.raw() {
            try check(tail.symbol.category == 10, "Unexpected material after paper special")
        }
        sheet.background = value
    }

    // A command handled by the reader ends the current run of characters.
    // Every other macro, including one supplied by the format, is expanded
    // first. The expansion can still contribute to a dash or quote pair.
    private enum Command: String {
        case documentclass, usepackage
        case setmainfont, setsansfont, setmonofont, newfontface, newfontfamily, fontspec
        case newcommand, renewcommand, providecommand, newenvironment, def, `let`, futurelet
        case begin, end, endgroup, pagestyle, tracinglostchars
        case directions = "TeXXeTstate", actualText = "XeTeXgenerateactualtext"
        case normalization = "XeTeXinputnormalization", addToHook = "AddToHook"
        case setlength, relax, noindent, par, addvspace, newpage, typeout
        case fontsize, selectfont, normalfont, normalsize
        case unskip, ignorespaces, space, controlSpace = " ", beginR, endR
    }

    private func step(_ token: TeXToken) throws {
        if token.symbol.category == 10 { finishCharacters(); try space(); return }
        let skipping = ignoringSpaces
        ignoringSpaces = false
        switch token.symbol.category {
        case 1: finishCharacters(); try push(""); return
        case 2: finishCharacters(); try pop(""); return
        case 11, 12:
            if case .character(let c, _) = token.symbol { try put(c); return }
        default: break
        }
        // A definition in a TeX group temporarily takes precedence
        // over even the native commands. The engine restores the old
        // meaning at the end of the group.
        let meaning = job.getMeaning(token)
        if case .macro? = meaning,
           !job.sameMeaning(meaning, format[token.symbol], leftSymbol: token.symbol, rightSymbol: token.symbol) {
            ignoringSpaces = skipping
            try check(try job.expandOne(token), "Cannot expand article macro")
            return
        }
        guard let name = token.symbol.name else { throw job.fail("Unsupported token: " + token.symbol.notation) }
        if job.primitiveName(token) == "relax" {
            finishCharacters()
            return
        }
        switch name {
        case "csname", "ifx", "else", "fi", "expandafter":
            ignoringSpaces = skipping
            try check(try job.expandOne(token), "Cannot expand article command")
            return
        default: break
        }
        if faces[name] != nil {
            finishCharacters()
            style.family = name
            style.direct = nil
            selectFont()
            return
        }
        guard let command = Command(rawValue: name) else {
            ignoringSpaces = skipping
            guard case .macro? = meaning, try job.expandOne(token) else {
                throw job.fail("Unsupported native text command: " + token.symbol.notation)
            }
            return
        }
        finishCharacters()
        switch command {
        case .documentclass: try documentClass()
        case .usepackage:
            let settings = try options()
            let package = try job.textArg()
            try check(specifiedClass && !started && !loadedFontspec && settings.isEmpty && package == "fontspec",
                      "Expected the fontspec package")
            for name in ["setmainfont", "setsansfont", "setmonofont", "newfontface", "newfontfamily",
                         "fontspec", "rmfamily", "sffamily", "ttfamily"] {
                reserve(name)
            }
            loadedFontspec = true
        case .setmainfont, .setsansfont, .setmonofont, .newfontface, .newfontfamily, .fontspec:
            try declare(name)
        case .newcommand, .renewcommand, .providecommand: try job.newcommand(name, global: false)
        case .newenvironment: try newEnvironment()
        case .def: try job.define("def", global: false, prefixes: [])
        case .let, .futurelet:
            // Optional LaTeX arguments use the format lookahead helper.
            try check(token.point.file != job.io.entry, "Unsupported article assignment")
            try job.execute(token)
        case .begin: try begin()
        case .end: try end()
        case .endgroup:
            guard let env = environments.popLast() else {
                throw job.fail("Extra endgroup")
            }
            try pop(env)
        case .pagestyle:
            try check(!started && (try job.textArg()) == "empty", "Expected an empty page style")
            emptyStyle = true
        case .directions: style.directions = try flag()
        case .actualText: style.actualText = try flag()
        case .tracinglostchars: try job.scanOptionalEquals(); _ = try job.integer()
        case .normalization: try job.execute(token)
        case .setlength: try setLength()
        case .addToHook: try paperHook()
        case .relax: break
        case .noindent:
            try check(started, "Paragraph before the document")
            if !horizontal && pendingBox == nil { indent = false; horizontal = true }
        case .par: try flush()
        case .addvspace:
            try check(started && !horizontal && mini == nil && pendingBox == nil,
                      "Expected space between paragraphs")
            let d = try length(job.argument())
            try check(d >= 0, "Negative vertical space")
            pendingSkip = max(pendingSkip, d)
        case .newpage:
            try check(started && mini == nil, "Page break outside the main article")
            try flush()
            startsPage = true
            topSpacing = 0
            pendingSkip = 0
        case .typeout:
            let message = try job.diagnosticText(tokens: job.argument(), typeout: true)
            messageBytes += message.utf8.count
            try check(messages.count < 1024 && messageBytes <= 262144, "Too much article log text")
            messages.append(message)
        case .fontsize: style.pendingSize = (try size(), try size(allowZero: true))
        case .selectfont: selectFont()
        case .normalfont:
            style.family = "rmfamily"
            style.direct = nil
            selectFont()
        case .normalsize: setSize(655360, baseline: 786432)
        case .unskip: unskip()
        case .ignorespaces: ignoringSpaces = true
        case .space:
            ignoringSpaces = skipping
            try space()
        case .controlSpace:
            // A control space uses the normal interword glue only for
            // itself. A following ordinary space still sees the sentence.
            try space(uniform: true)
        case .beginR:
            try check(started && style.directions && !inRTL && pendingBox == nil,
                      "Expected an outer right-to-left span")
            horizontal = true
            if let last = items.indices.last { items[last].followedByDirection = true }
            boundary += 1
        case .endR:
            try check(style.directions && inRTL, "Unmatched right-to-left span")
            boundary += 1
        }
    }
}
#endif
