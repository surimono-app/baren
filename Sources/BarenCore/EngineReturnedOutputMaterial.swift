extension EngineJob {
    func prepareReturnedOutputMaterial(_ list: [PackedVerticalNode], at source: SourcePoint) throws
        -> NativeOutputReturn.Builder {
        var result = NativeOutputReturn.Builder()
        for node in list {
            try JobDeadline.check()
            switch node {
            case .box(let box):
                result.append(.box(box, writes: try copyStoredOperations(box.writes, stored: false), source))
            case let .rule(width, height, depth, point):
                // The receiving vertical list owns the width. Keep nil
                // distinct from an explicit zero through further returns.
                var box = try packVerticalNodes([.rule(width: width, height: height, depth: depth, point: point)],
                    to: .natural, maxDepth: 1_073_741_823, at: point, observesPacking: false)
                box.representedVerticalNodeType = 3
                box.hasRunningRuleWidth = width == nil
                result.append(.box(box, writes: [:], point))
            case .glue(let glue, let leader): result.append(.glue(glue, leader: leader))
            case .kern(let amount): result.append(.kern(amount))
            case .penalty(let value): result.append(.penalty(value))
            case let .mark(mark, point): result.append(.mark(.pageMark(.tex(mark)), point))
            case let .deferredIO(id, savesPosition, point):
                let copies = try copyStoredOperations([id], stored: false)
                guard let copy = copies[id] else { throw fail("Missing returned output operation", at: point) }
                result.append(.mark(savesPosition ? .savePosition(copy) : .write(copy), point))
            case let .color(instruction, point): result.append(.mark(.color(instruction), point))
            case let .destination(name, point, _): result.append(.mark(.anchor(name), point))
            case .positionedSpecial(let value, let point): result.append(.mark(.positionedSpecial(value), point))
            case .pageSpecial(let value): result.append(.mark(value.mark, value.source))
            case .pgfDeclaration(let special): result.append(.mark(.pgf(special), special.source))
            case .previousDepth:
                throw fail("A previous-depth control node returned by a custom native output routine is unsupported", at: source)
            }
        }
        return result
    }

    // These nodes have already entered the outer list. Their pending write
    // IDs belong to those occurrences and must survive the discarded paint.
    // Only newly returned output boxes allocate new pending copies.
    func prepareNativeContributionSuffix(_ column: NativeColumnMaterial,
        in layout: inout ParagraphLayout, at source: SourcePoint) throws -> [NativeOutputContribution] {
        var result: [NativeOutputContribution] = []
        var boxes = 0
        var retainedOperations: [Int] = []
        for node in column.contributionSuffix {
            try JobDeadline.check()
            switch node {
            case .inTextFloat(let box):
                throw fail("An in-text float in a custom output suffix is unsupported", at: box.source)
            case .line(let line):
                let box = try line.install(as: allocateBoxID(), in: &layout)
                var writes: [Int: Int] = [:]
                for id in box.writes {
                    guard io.pending[id] != nil else {
                        throw fail("Missing pending operation in a native contribution suffix", at: line.source)
                    }
                    writes[id] = id
                    retainedOperations.append(id)
                }
                result.append(.box(box, writes: writes, line.source))
                boxes += 1
            case .box(let material):
                guard material.shift == 0 else {
                    throw fail("A shifted outer box in a returned native contribution suffix is unsupported", at: material.source)
                }
                for id in material.box.writes {
                    guard let pending = material.writeMapping[id], io.pending[pending] != nil else {
                        throw fail("Missing pending box operation in a native contribution suffix", at: material.source)
                    }
                    retainedOperations.append(pending)
                }
                result.append(.box(material.box, writes: material.writeMapping, material.source))
                boxes += 1
            case .glue(let value, let leader): result.append(.glue(value, leader: leader))
            case .kern(let value): result.append(.kern(value))
            case .penalty(let value): result.append(.penalty(value))
            case .emptyVBox:
                result.append(.box(.emptyVerticalBox(id: allocateBoxID()), writes: [:], source))
                boxes += 1
            case .emptyWrite:
                let id = try queueOperation(.init(operation: .write(-1, []), point: source), stored: false)
                result.append(.mark(.write(id), source))
            case let .mark(mark, point):
                switch mark {
                case .pageMark(.tex), .positionedSpecial, .color, .anchor, .dviPaper, .documentView: break
                case .write(let id), .savePosition(let id):
                    guard io.pending[id] != nil else {
                        throw fail("Missing pending operation in a native contribution suffix", at: point)
                    }
                    retainedOperations.append(id)
                case .pgf(let special):
                    guard case .object = special.body else {
                        throw fail("A non-declaration PGF special in a returned native contribution suffix is unsupported", at: point)
                    }
                default:
                    throw fail("An unrepresented special or insertion in a returned native contribution suffix is unsupported", at: point)
                }
                result.append(.mark(mark, point))
            case .paintedFloat:
                throw fail("Missing original in-text float material", at: source)
            case .unsupported(let reason):
                throw fail("Incomplete native contribution suffix: " + reason, at: source)
            }
        }
        guard boxes == column.suffixBoxCount else {
            throw fail("An unrepresented outer box in a returned native contribution suffix is unsupported", at: source)
        }
        guard retainedOperations == column.suffixDeferredOperations else {
            throw fail("The pending operation order of a native contribution suffix is incomplete", at: source)
        }
        return result
    }
}
