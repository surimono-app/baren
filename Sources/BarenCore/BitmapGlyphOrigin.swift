/// The baseline convention used when displaying original METAFONT pixels.
/// This is an output setting: it never changes TeX metrics, Page IR, or DVI.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum BarenBitmapOrigin: String, Codable, Sendable {
    /// Preserve GF coordinates, also used by the existing display assets.
    case metafont
    /// Match dvipdfmx's PK CharProc origin, one source bitmap pixel lower.
    case dvipdfmx
}
