// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

import BarenParagraph

/// Parameters captured and restored as a group when TeX enters or leaves a scope.
package struct ParagraphParameters: Sendable, Equatable {
    var binaryOperatorPenalty: Int64 = 700
    var relationPenalty: Int64 = 500
    var horizontalBadness: Int64 = 1000
    var verticalBadness: Int64 = 1000
    var lowercaseCodes: [Int: Int] = [:]
    var xeCharacterFormat: XeCharacterFormat?
    func lowercaseCode(forByte byte: UInt8) -> Int {
        let code = Int(byte)
        if let value = lowercaseCodes[code] { return value }
        if let format = xeCharacterFormat { return format.caseCode(code, upper: false) }
        return EngineJob.defaultCaseCode(code, upper: false)
    }
    var language: Int64 = 0
    var leftHyphenMinimum: Int64 = 2
    var rightHyphenMinimum: Int64 = 3
    var uppercaseHyphenation: Int64 = 1
    var languageID: Int { (1...255).contains(language) ? Int(language) : 0 }
    var lineSettings = LineBreakSettings()
    var usesLineSettings = false
    var protrusionLevel: Int64 = 0
    var expansionLevel: Int64 = 0
    var paragraphMeasureSP: Int64?
    var space = TeXGlue()
    var sentenceSpace = TeXGlue()
    static let horizontalParameters: Set<String> = [
        "pretolerance", "tolerance", "hangafter", "looseness", "linepenalty", "adjdemerits", "doublehyphendemerits", "finalhyphendemerits"
    ]

    static let integers: [String: WritableKeyPath<Self, Int64>] = [
        "hbadness": \.horizontalBadness, "vbadness": \.verticalBadness,
        "binoppenalty": \.binaryOperatorPenalty, "relpenalty": \.relationPenalty,
        "language": \.language, "lefthyphenmin": \.leftHyphenMinimum, "righthyphenmin": \.rightHyphenMinimum,
        "uchyph": \.uppercaseHyphenation,
        "pretolerance": \.lineSettings.pretolerance, "tolerance": \.lineSettings.tolerance,
        "hangafter": \.lineSettings.hangAfter, "looseness": \.lineSettings.looseness, "linepenalty": \.lineSettings.linePenalty, "adjdemerits": \.lineSettings.adjacentDemerits,
        "doublehyphendemerits": \.lineSettings.doubleHyphenDemerits, "finalhyphendemerits": \.lineSettings.finalHyphenDemerits
    ]
}

extension EngineJob {
    // Test the current meaning but keep the original token. The paragraph
    // entry hook can replace its definition before TeX reads it again.
    static func startsParagraphAsCharacter(_ token: TeXToken, meaning: TeXMeaning?) -> Bool {
        let category: Int?
        switch meaning {
        case .characterConstant?, .japaneseCharacterConstant?: return true
        case .alias(let original)?: category = original.category
        default: category = token.symbol.category
        }
        switch category {
        case 3, 11, 12, 16, 17, 18, 19: return true
        default: return false
        }
    }

    /// Insert the format's everypar tokens after entering horizontal mode and
    /// before the character or command that triggered the transition.
    func startEveryPar(before token: TeXToken, hook: [TeXToken]) throws -> Bool {
        guard (document || !verticalBoxLevels.isEmpty), !inMathMode, !inRestrictedHorizontalBox else { return false }
        let meaning = getMeaning(token)
        let name = primitiveName(token, meaning: meaning)
        let explicit = name == "indent" || name == "noindent" || name == "leavevmode"
        let character = Self.startsParagraphAsCharacter(token, meaning: meaning)
        let companion = fontProfile == .computerModern && name.map { EncodedTextSymbol.named[$0] != nil || EncodedTextSymbol.composites.contains($0) } == true
        let table = name == "baren@begintabular" && pageProfileActive && !usesBuiltinDocumentClass
        guard explicit || character || companion || table || FixedGlue(name, along: .horizontal) != nil ||
              ["char", "rule", "vrule", "discretionary", "-", "quad", "hskip", "unhbox", "unhcopy", " ",
               "(", "href", "hyperlink"].contains(name) else { return false }
        if pageProbeIndex == events.count, pageProbe?.currentSpaceFactor != nil { return false }
        try advanceLayoutProbe()
        guard pageProbe?.currentSpaceFactor == nil else { return false }
        // The pinned LaTeX format's hidden everypar program first assigns
        // its indent box, before the user-visible everypar register. This
        // adapter omits that box operation; do not postpone a pending token
        // until an unrelated assignment in the next output routine.
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment at standard paragraph entry is unsupported")
        }
        // A custom vertical list can hold a nonpainting prefix before the
        // first paragraph. Return it while still in vertical mode; waiting
        // for the first character would move its special/write to the line
        // baseline after an explicit noindent or an everypar entry.
        try prepareExplicitOutputText(at: token.point, startingParagraph: true)
        if hookRegistry.startsParagraph, token.symbol.name != "baren@raw@noindent" {
            // The kernel enters horizontal mode without the original
            // indent box. Hook code can change both parindent and everypar.
            let indent = name == "noindent" ? nil : state.dimensions["parindent"]
            paragraphEntries.append(ParagraphEntry(point: token.point, indent: indent,
                                                    group: saved.count, level: verticalBoxLevels.count))
            emit(.indent(false, token.point))
            var tail = [controlToken("baren@afterparabegin")]
            if !explicit { tail.append(token) }
            try push(tail)
            try useNamedHook("para/begin")
            return true
        }
        if name == "indent" || name == "noindent" { emit(.indent(name == "indent", token.point)) }
        else if state.dimensions["parindent"] == 0 {
            // A zero-width indent box is still present when everypar starts.
            // An explicit noindent above leaves the list empty for the hook.
            emit(.indent(true, token.point))
        } else { emit(.leaveVerticalMode(token.point)) }
        try push(explicit ? hook : hook + [token])
        return true
    }

    struct ParagraphEntry {
        let point: SourcePoint
        let indent: Int64?
        let group: Int
        let level: Int
    }

    func finishParagraphBeginHook() throws {
        guard let entry = paragraphEntries.popLast(), entry.group == saved.count,
              entry.level == verticalBoxLevels.count, !inRestrictedHorizontalBox, !inMathMode else {
            throw fail("Unbalanced paragraph begin hook")
        }
        try advanceLayoutProbe()
        guard pageProbe?.currentSpaceFactor != nil else {
            throw fail("The para/begin hook must finish in horizontal mode")
        }
        // Even a void indent box ends the hook's ligature/kern run.
        textGroupBoundary()
        if let width = entry.indent {
            // The saved box keeps its original width, even when the
            // hook changed the width to use for subsequent paragraphs.
            let next = state.dimensions["parindent"] ?? 0
            if width != next { emit(.dimension("parindent", width)) }
            emit(.indent(true, entry.point))
            if width != next { emit(.dimension("parindent", next)) }
        }
        try push(state.tokenLists[12] ?? [])
    }

    func assignParagraphShape(global: Bool) throws {
        try scanOptionalEquals()
        let count = try integer()
        guard count <= 8192 else { throw fail("Paragraph shape exceeds 8192 lines") }
        var shape: [LineMeasure] = []
        for _ in 0..<max(0, count) {
            shape.append(try LineMeasure(indentSP: readDimension(), widthSP: readDimension()))
        }
        state.paragraph.lineSettings.shape = shape
        state.paragraph.usesLineSettings = true
        if global {
            for i in saved.indices {
                saved[i].paragraph.lineSettings.shape = shape
                saved[i].paragraph.usesLineSettings = true
            }
        }
        emit(.paragraphParameters(state.paragraph))
    }

    func resetParagraphShape() throws {
        let settings = state.paragraph.lineSettings
        guard settings.looseness != 0 || settings.hangAfter != 1 || settings.hangingIndentSP != 0 || !settings.shape.isEmpty else { return }
        state.paragraph.lineSettings.looseness = 0
        state.paragraph.lineSettings.hangAfter = 1
        state.paragraph.lineSettings.hangingIndentSP = 0
        state.paragraph.lineSettings.shape = []
        state.dimensions["hangindent"] = 0
        emit(.paragraphParameters(state.paragraph))
    }

    func paragraphShapeDimension(_ name: String, deferBranchAt depth: Int? = nil) throws -> Int64 {
        let raw = try integer(deferBranchAt: depth)
        let shape = state.paragraph.lineSettings.shape
        guard raw > 0, !shape.isEmpty else { return 0 }
        let index = name == "parshapedimen" ? (raw/2 + raw%2) : raw
        let row = shape[min(index, shape.count)-1]
        return name == "parshapeindent" || (name == "parshapedimen" && !raw.isMultiple(of: 2)) ? row.indentSP : row.widthSP
    }
}
