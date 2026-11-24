import Foundation

enum SuggestionText {
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func merchantKey(_ text: String) -> String {
        let words = folded(text).split { !$0.isLetter && !$0.isNumber }
        return words.filter {
            !["inc", "llc", "ltd", "co", "pos", "debit"].contains($0)
                && !(words.count > 1 && $0.allSatisfy(\.isNumber))
        }.joined(separator: " ")
    }

    /// Bound untrusted free text before embedding it or putting it in the model's context window.
    static func excerpt(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = clean.utf8
        guard bytes.count > limit else { return clean }
        var end = bytes.index(bytes.startIndex, offsetBy: limit)
        while end > bytes.startIndex && bytes[end] & 0xC0 == 0x80 { end = bytes.index(before: end) }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    static let omission = "\n…\n"

    /// Preserve a late correction to a long note as well as its opening context.
    static func bookends(_ text: String, limit: Int) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.utf8.count > limit else { return clean }
        guard limit > omission.utf8.count else { return excerpt(clean, limit: limit) }
        let budget = limit - omission.utf8.count
        let head = budget / 2
        let tail = clean.utf8.suffix(budget - head).drop { $0 & 0xC0 == 0x80 }
        return excerpt(clean, limit: head) + omission + String(decoding: tail, as: UTF8.self)
    }
}
