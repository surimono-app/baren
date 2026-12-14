// Physical annotation margins are dimension parameters, independently
// assignable in both PDF and DVI modes. Register assignment itself never
// creates an annotation or authorizes the corresponding PDF operation.
enum PDFTeXMargins {
    static let names = ["pdflinkmargin", "pdfdestmargin", "pdfthreadmargin"]
}

// Integer state installed by the pinned pdfLaTeX format. In DVI mode these
// parameters remain readable and assignable, but never select a PDF writer.
// pdfTeX normalizes compression settings when producing PDF objects/streams;
// doing so during an ordinary DVI assignment would change observable values.
// Frozen original observations: Tests/Fixtures/pdf-settings/expected.json.
struct PDFTeXIntegerParameters {
    var compression: Int64 = 9
    var objectCompression: Int64 = 2
    var majorVersion: Int64 = 1
    var minorVersion: Int64 = 7
    var generateUnicode: Int64 = 1
    var imageResolution: Int64 = 72

    static let parameters: [String: WritableKeyPath<PDFTeXIntegerParameters, Int64>] = [
        "pdfcompresslevel": \.compression,
        "pdfobjcompresslevel": \.objectCompression,
        "pdfmajorversion": \.majorVersion,
        "pdfminorversion": \.minorVersion,
        "pdfgentounicode": \.generateUnicode,
        "pdfimageresolution": \.imageResolution
    ]

    // This is an original primitive spelling, not a user-created \let alias.
    // Its printed meaning is the canonical name, and ifpdfprimitive accepts it.
    static let aliases = ["pdfoptionpdfminorversion": "pdfminorversion"]
}
