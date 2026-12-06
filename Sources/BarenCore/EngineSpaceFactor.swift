// Default LaTeX sfcode values for the printable ASCII profile. The final
// punctuation after a capital does not create a sentence-ending space.
func defaultSpaceFactorCode(_ byte: UInt32) -> Int {
    switch byte {
    case 65...90: return 999
    case 33, 46, 63: return 3000
    case 58: return 2000
    case 59: return 1500
    case 44: return 1250
    case 39, 41, 93: return 0
    default: return 1000
    }
}
