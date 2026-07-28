import Foundation

/// An 8-character pairing code (~40 bits of entropy) is the whole "account system".
/// Ambiguous glyphs (0/O, 1/I/L) are excluded so a code can be read out loud.
enum PairingCode {

    static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    static let length = 8

    static func generate() -> String {
        String((0..<length).map { _ in alphabet.randomElement()! })
    }

    /// Strips anything the user may have pasted (dashes, spaces, lowercase).
    static func sanitize(_ raw: String) -> String {
        let allowed = Set(alphabet)
        let cleaned = raw.uppercased().filter { allowed.contains($0) }
        return String(cleaned.prefix(length))
    }

    /// "ABCD-EFGH" for display only. Never stored in this form.
    static func formatted(_ code: String) -> String {
        guard code.count > 4 else { return code }
        let index = code.index(code.startIndex, offsetBy: 4)
        return "\(code[code.startIndex..<index])-\(code[index...])"
    }

    static func isComplete(_ code: String) -> Bool {
        code.count == length
    }
}
