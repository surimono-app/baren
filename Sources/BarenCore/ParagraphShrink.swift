import BarenParagraph

private extension TeXGlue {
    var hasInfiniteShrink: Bool { shrink.order != 0 && shrink.amountSP != 0 }
}

/// TeX checks the glue nodes remaining at line_break. Scanning is too early
/// (unskip, the final glue and packed boxes), and totaling the line is too
/// late (opposite coefficients can cancel). A display is packed separately.
enum ParagraphShrink {
    private static let error = BarenError("Infinite glue shrinkage found in a paragraph")

    static func validate(_ words: [ParagraphWord], settings: LineBreakSettings) throws {
        if settings.left.hasInfiniteShrink || settings.right.hasInfiniteShrink
            || settings.lastLineFill.hasInfiniteShrink {
            throw error
        }
        for word in words {
            // The compact interword gap stores finite amounts only.
            if word.additionalLeading.contains(where: \.hasInfiniteShrink) {
                throw error
            }
            for index in word.fragments.indices {
                if word.fragments[index].flexGlue?.hasInfiniteShrink == true
                    || word.fragments[index].formula?.box.inlineGlues.contains(where: { $0.glue.hasInfiniteShrink }) == true {
                    throw error
                }
            }
        }
    }
}
