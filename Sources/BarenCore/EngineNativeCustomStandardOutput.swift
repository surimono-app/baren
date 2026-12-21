// A custom output program has already expanded its @outputpage wrapper.
// Compose the current output box in a detached standard frame, execute the
// one native action, then resume that same program and assignment scope.
final class NativeCustomStandardOutputContext {
    var frame: ParagraphLayout
    let entryState: TeXState
    var used = false
    var acceptsFloatPages = false
    var enteredColumn = false
    var activeFieldGroup: Int?
    var packedDriverFields = false

    init(frame: ParagraphLayout, state: TeXState) {
        self.frame = frame
        self.entryState = state
    }
}

extension EngineJob {
    func executeNativeCustomStandardOutput() throws {
        guard let output = nativeCustomStandardOutput,
              isRunningNativeCustomOutput, !isApplyingPageCounterActions,
              !isPackingStandardOutputLayer, !isMeasuringNativeColumn,
              standardOutputPageContext == nil, !inMathMode,
              verticalBoxLevels.count == 1,
              let level = verticalBoxLevels.last,
              groups.indices.contains(level.group - 1),
              groups[level.group - 1].kind == .output,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              assignmentPrefixes.isEmpty else {
            throw fail("A standard physical page requires an ordinary custom output scope")
        }
        // Local changes that the detached frame cannot transport are rejected
        // at the action, even if the output group would restore them later.
        let frameNames = ["paperwidth", "paperheight", "textwidth", "textheight",
                          "oddsidemargin", "evensidemargin", "topmargin",
                          "headheight", "headsep", "footskip", "hoffset", "voffset"]
        guard frameNames.allSatisfy({ state.dimensions[$0] == output.entryState.dimensions[$0] }),
              state.pageStyle == output.entryState.pageStyle,
              state.classHeadID == output.entryState.classHeadID,
              state.plainFolio == output.entryState.plainFolio,
              state.pageFormat == output.entryState.pageFormat,
              state.explicitPDFMedia.width == output.entryState.explicitPDFMedia.width,
              state.explicitPDFMedia.height == output.entryState.explicitPDFMedia.height else {
            throw fail("Changed physical frame or page style inside custom standard output is unsupported")
        }
        // A live class style expands the fields from the current output
        // group at the physical action. A detached stock frame cannot do so.
        let usePageStyle = output.frame.hasLiveStyleCommand
        // Some classes install the regular fields directly after selecting
        // the empty style. Never replace an explicit one-page choice.
        let changedEmptyFieldID = output.frame.usesRegularEmptyStyle && !emptyRunningMaterial
            ? try changedRegularFieldID() : nil
        let liveFields = changedEmptyFieldID != nil || usePageStyle || ((output.acceptsFloatPages || output.enteredColumn)
            && (output.frame.hasLivePageOverride || (state.classHeadID ?? 0) < 0))
        let fixedFields = liveFields ? [] : ["@oddhead", "@evenhead", "@oddfoot", "@evenfoot"]
        let frameControls = frameNames + fixedFields + ["ps@plain", "ps@empty", "ps@headings", "thepage", "if@twoside",
            "normalsfcodes", "normalcolor", "default@color", "hbox", "vbox", "box",
            "moveright", "vskip", "hb@xt@", "color@hbox", "color@endbox", "@begindvi",
            "@thehead", "@thefoot", "@themargin", "if@specialpage", "@specialstyle",
            "dp", "ht", "@tempboxa", "@outputbox", "baselineskip", "lineskip", "lineskiplimit",
            "encodingdefault", "familydefault", "seriesdefault", "shapedefault", "normalsize"]
        for name in frameControls {
            let symbol = TeXSymbol.control(name)
            guard sameMeaning(state.definitions[symbol], output.entryState.definitions[symbol],
                              leftSymbol: symbol, rightSymbol: symbol) else {
                throw fail("Changed physical frame commands inside custom standard output are unsupported")
            }
        }
        // An unchanged entry snapshot is not proof of the stock command:
        // the document may already have replaced a primitive or register.
        for name in frameNames + ["@colht"] {
            let token = controlToken(name)
            if let index = Self.formatDimensions.first(where: { $0.value == name })?.key {
                guard case .dimensionRegister(let actual)? = getMeaning(token), actual == index else {
                    throw fail("Nonstandard physical frame registers in custom standard output are unsupported")
                }
            } else if !isOriginalPrimitive(token) {
                throw fail("Nonstandard physical frame registers in custom standard output are unsupported")
            }
        }
        guard state.dimensions["z@"] == 0, glue(.numbered(11)) == .init(),
              ["hbox", "vbox", "setbox", "box", "unvbox", "vskip", "dp", "ht", "hfil", "vfil"]
                .allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
              ["moveright", "color@hbox", "color@endbox", "@begindvi", "@thehead", "@thefoot",
               "@themargin", "if@specialpage", "@specialstyle"]
                .allSatisfy({ getMeaning(controlToken($0)) == nil }),
              sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
                || sameMeaning(controlToken("if@twoside"), controlToken("iffalse")) else {
            throw fail("Nonstandard drawing commands in custom standard output are unsupported")
        }
        for name in ["hb@xt@", "@tempboxa", "@outputbox", "color@begingroup", "color@endgroup",
                     "@typeset@protect", "z@skip", "z@"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("Nonstandard drawing commands in custom standard output are unsupported")
            }
        }
        // A non-kernel color reset must run inside both live fields.
        // An unchanged entry snapshot alone cannot prove a valid driver.
        let needsDriver = try !hasKernelMeaning(controlToken("normalcolor"), named: "normalcolor")
        if needsDriver {
            guard liveFields, try hasRunningDriverColor() else {
                throw fail("Nonstandard drawing commands in custom standard output are unsupported")
            }
        }
        try advanceNativeCustomOutputProbe()
        guard var material = pageProbe, material.canCaptureExplicitOutput,
              PhysicalPageLimit.allows(after: material.physicalShipoutCount),
              let dimensions = explicitOutput.activeDimensions else {
            throw fail("Unprocessed material before a custom standard physical page")
        }
        let register = try scanArgument([controlToken("@outputbox")]) { try countIndex() }
        let box = state.boxes[register]
        guard box == nil || box!.depth > InterlineGap.ignoredDepth else {
            throw fail("Returned native column depth at or below -1000pt is unsupported")
        }
        var recovered: [Int: String] = [:]
        if let box {
            recovered = try replacementDestinations([], box: box, layout: material)
        }
        let replacements = try copyStoredOperations(box?.writes ?? [], stored: false)
        let number = material.pageNumber
        let marks = activeOutputMarks ?? explicitOutput.marks
        let eventStart = events.count
        let oldIndex = pageProbeIndex
        let oldDimensions = standardOutputDimensions
        pageProbe = nil
        isRunningNativeCustomOutput = false
        standardOutputDimensions = dimensions
        defer {
            events.removeSubrange(eventStart..<events.count)
            pageProbeIndex = oldIndex
            pageProbe = material
            standardOutputDimensions = oldDimensions
            isRunningNativeCustomOutput = true
        }
        // Transfer the original box once. The body writes have already
        // been copied. The header can still inspect the box before the footer.
        guard detachedOutputBox == nil else { throw fail("Nested custom physical output box") }
        if liveFields, let box { detachedOutputBox = (register, RunningOutputBox(box), false) }
        defer { detachedOutputBox = nil }
        takeBox(register)
        let (page, transition) = try {
            // The output routine's vertical scanner belongs to the suspended
            // program. Package a live class head in the detached frame, then
            // resume the scanner before running the physical page actions.
            output.packedDriverFields = false
            if liveFields {
                verticalBoxLevels.removeLast()
                output.activeFieldGroup = level.group
            }
            defer {
                if liveFields {
                    output.activeFieldGroup = nil
                    verticalBoxLevels.append(level)
                }
            }
            // The one-page setup belongs to the physical page, not to
            // the whole output routine. A second @outputpage can run in
            // this very group and must see the original fields.
            if usePageStyle { beginGroup(.semiSimple, semi: true) }
            let result = try output.frame.composeNativeCustomStandardPage(box,
                material: material, writes: (box?.writes ?? []).map { replacements[$0]! },
                replacements: replacements, allowNavigation: true,
                destinationsAtWrites: recovered, number: number, marks: marks,
                dimensions: dimensions, physicalCount: material.physicalShipoutCount,
                changedEmptyFieldID: changedEmptyFieldID)
            guard !needsDriver || output.packedDriverFields else {
                throw fail("A custom color reset requires live header and footer material")
            }
            if usePageStyle {
                guard afterGroupTokens[saved.count, default: []].isEmpty else {
                    throw fail("After-group tokens in a live custom page style are unsupported")
                }
                try endGroup(semi: true)
            }
            guard !liveFields || verticalBoxLevels.isEmpty else {
                throw fail("Unbalanced box while packing a live float page")
            }
            return result
        }()
        try recordClassTopOutput(box)
        releaseColumnDestinations(on: page)
        try runStandardOutputPage(transition, expandedAction: true,
                                  existingOutputGroupDepth: level.group)
        try material.appendNativeCustomStandardPage(page, number: number + 1)
        output.used = true
    }
}
