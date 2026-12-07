// Original EC metrics selected by unmodified t1cmr.fd.
enum ECTextFonts {
    static let sources: [(String, [UInt8])] = [
        ("ecrm0500", PackageResources.ecrm0500_tfm),
        ("ecrm0600", PackageResources.ecrm0600_tfm),
        ("ecrm0700", PackageResources.ecrm0700_tfm),
        ("ecrm0800", PackageResources.ecrm0800_tfm),
        ("ecrm0900", PackageResources.ecrm0900_tfm),
        ("ecrm1000", PackageResources.ecrm1000_tfm),
        ("ecrm1095", PackageResources.ecrm1095_tfm),
        ("ecrm1200", PackageResources.ecrm1200_tfm),
        ("ecrm1440", PackageResources.ecrm1440_tfm),
        ("ecrm1728", PackageResources.ecrm1728_tfm),
        ("ecrm2074", PackageResources.ecrm2074_tfm),
        ("ecrm2488", PackageResources.ecrm2488_tfm),
        ("ecrm2986", PackageResources.ecrm2986_tfm),
        ("ecrm3583", PackageResources.ecrm3583_tfm),
        ("ecti0500", PackageResources.ecti0500_tfm),
        ("ecti0600", PackageResources.ecti0600_tfm),
        ("ecti0700", PackageResources.ecti0700_tfm),
        ("ecti0800", PackageResources.ecti0800_tfm),
        ("ecti0900", PackageResources.ecti0900_tfm),
        ("ecti1000", PackageResources.ecti1000_tfm),
        ("ecti1095", PackageResources.ecti1095_tfm),
        ("ecti1200", PackageResources.ecti1200_tfm),
        ("ecti1440", PackageResources.ecti1440_tfm),
        ("ecti1728", PackageResources.ecti1728_tfm),
        ("ecti2074", PackageResources.ecti2074_tfm),
        ("ecti2488", PackageResources.ecti2488_tfm),
        ("ecti2986", PackageResources.ecti2986_tfm),
        ("ecti3583", PackageResources.ecti3583_tfm),
        ("ecsl0500", PackageResources.ecsl0500_tfm),
        ("ecsl0600", PackageResources.ecsl0600_tfm),
        ("ecsl0700", PackageResources.ecsl0700_tfm),
        ("ecsl0800", PackageResources.ecsl0800_tfm),
        ("ecsl0900", PackageResources.ecsl0900_tfm),
        ("ecsl1000", PackageResources.ecsl1000_tfm),
        ("ecsl1095", PackageResources.ecsl1095_tfm),
        ("ecsl1200", PackageResources.ecsl1200_tfm),
        ("ecsl1440", PackageResources.ecsl1440_tfm),
        ("ecsl1728", PackageResources.ecsl1728_tfm),
        ("ecsl2074", PackageResources.ecsl2074_tfm),
        ("ecsl2488", PackageResources.ecsl2488_tfm),
        ("ecsl2986", PackageResources.ecsl2986_tfm),
        ("ecsl3583", PackageResources.ecsl3583_tfm),
        ("ecbx0500", PackageResources.ecbx0500_tfm),
        ("ecbx0600", PackageResources.ecbx0600_tfm),
        ("ecbx0700", PackageResources.ecbx0700_tfm),
        ("ecbx0800", PackageResources.ecbx0800_tfm),
        ("ecbx0900", PackageResources.ecbx0900_tfm),
        ("ecbx1000", PackageResources.ecbx1000_tfm),
        ("ecbx1095", PackageResources.ecbx1095_tfm),
        ("ecbx1200", PackageResources.ecbx1200_tfm),
        ("ecbx1440", PackageResources.ecbx1440_tfm),
        ("ecbx1728", PackageResources.ecbx1728_tfm),
        ("ecbx2074", PackageResources.ecbx2074_tfm),
        ("ecbx2488", PackageResources.ecbx2488_tfm),
        ("ecbx2986", PackageResources.ecbx2986_tfm),
        ("ecbx3583", PackageResources.ecbx3583_tfm),
        ("eccc0500", PackageResources.eccc0500_tfm),
        ("eccc0600", PackageResources.eccc0600_tfm),
        ("eccc0700", PackageResources.eccc0700_tfm),
        ("eccc0800", PackageResources.eccc0800_tfm),
        ("eccc0900", PackageResources.eccc0900_tfm),
        ("eccc1000", PackageResources.eccc1000_tfm),
        ("eccc1095", PackageResources.eccc1095_tfm),
        ("eccc1200", PackageResources.eccc1200_tfm),
        ("eccc1440", PackageResources.eccc1440_tfm),
        ("eccc1728", PackageResources.eccc1728_tfm),
        ("eccc2074", PackageResources.eccc2074_tfm),
        ("eccc2488", PackageResources.eccc2488_tfm),
        ("eccc2986", PackageResources.eccc2986_tfm),
        ("eccc3583", PackageResources.eccc3583_tfm),
    ]
    static let names = Set(sources.map { $0.0 })
    static let displayedSlots: Set<UInt8> = Set(0...255)
}

extension BarenFontFace {
    var isCork: Bool {
        switch self {
        case .psnfss(let physical): return physical.isT1
        case .psnfssPalatino: return true
        case .computerModern(let name): return ECTextFonts.names.contains(name)
        default: return false
        }
    }
}
