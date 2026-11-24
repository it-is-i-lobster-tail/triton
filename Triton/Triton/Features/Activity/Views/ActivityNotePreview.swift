import AppKit
import SwiftUI

struct ActivityNotePreview: View {
    let notes: String
    let query: String
    let width: CGFloat

    private static let bodyFont = NSFont.preferredFont(forTextStyle: .body)
    private static let matchFont = NSFont.systemFont(ofSize: bodyFont.pointSize, weight: .semibold)

    var body: some View {
        if !query.isEmpty, let match = notes.localizedStandardRange(of: query) {
            Text(excerpt(around: match))
        } else {
            Text(notes)
        }
    }

    private func excerpt(around match: Range<String.Index>) -> AttributedString {
        let words = notes.split(whereSeparator: \.isWhitespace)
        guard let first = words.firstIndex(where: { $0.endIndex > match.lowerBound }),
              let last = words.lastIndex(where: { $0.startIndex < match.upperBound }),
              first <= last else { return AttributedString() }

        // Keep a partially matched word whole, emphasizing only the matching characters.
        let start = words[first].startIndex
        let end = words[last].endIndex
        let highlight = max(start, match.lowerBound)..<min(end, match.upperBound)
        let text = NSMutableAttributedString()
        func run(_ string: String, font: NSFont = ActivityNotePreview.bodyFont) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: font])
        }
        text.append(run(String(notes[start..<highlight.lowerBound])))
        text.append(run(notes[highlight].split(whereSeparator: \.isWhitespace).joined(separator: " "), font: Self.matchFont))
        text.append(run(String(notes[highlight.upperBound..<end])))
        guard text.size().width.rounded(.up) <= width else { return AttributedString() }

        var leading = first
        var trailing = last
        var preferTrailing = true
        while leading > 0 || trailing + 1 < words.count {
            let append = leading == 0 || (preferTrailing && trailing + 1 < words.count)
            let candidate = NSMutableAttributedString(attributedString: text)
            if append {
                trailing += 1
                candidate.append(run(" " + words[trailing]))
            } else {
                leading -= 1
                candidate.insert(run(words[leading] + " "), at: 0)
            }
            guard candidate.size().width.rounded(.up) <= width else { break }
            text.setAttributedString(candidate)
            preferTrailing = !append
        }
        var result = AttributedString(text.string)
        result.font = Font(Self.bodyFont)
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
            if font as? NSFont == Self.matchFont, let styled = Range(range, in: result) {
                result[styled].font = Font(Self.matchFont)
            }
        }
        return result
    }
}
