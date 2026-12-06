// Page IR and the DVI writer use the driver's inch rounded to the nearest sp.
// TeX computes its one-inch origin by integer division during unit scanning.
// Keep that distinction explicit when a backend reports an integer position.
enum PageCoordinateOrigin {
    static let physicalOneInchSP: Int64 = 4_736_287
    static let texOneInchSP: Int64 = 7_227 * 65_536 / 100

    static func texPosition(_ physicalPosition: Int64) -> Int64 {
        physicalPosition - physicalOneInchSP + texOneInchSP
    }
}
