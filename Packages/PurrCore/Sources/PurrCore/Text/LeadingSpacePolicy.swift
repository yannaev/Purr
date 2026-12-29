import Foundation

/// Describes the text immediately to the left of the active caret when dictation begins.
public enum CursorPrecedingContext: Equatable, Sendable {
    /// Caret is at offset 0 (start of an empty or new text field).
    case startOfField
    /// Known character immediately preceding the caret.
    case character(Character)
    /// Target app does not expose caret text via Accessibility (e.g., Terminal / some Electron views).
    case unavailable
}

/// Pure policy deciding whether the first utterance of a dictation session needs a leading
/// space so words never glue together after punctuation or prior words (e.g., `допустим.Потом`).
public enum LeadingSpacePolicy {
    /// Characters after which a new word should attach directly with no space.
    private static let openingCharacters: Set<Character> = [
        "(", "[", "{", "\"", "'", "«", "„", "“", "‘", "`", "/", "\\", "-", "—", "–"
    ]

    /// Leading punctuation that should attach directly to the previous character without a space.
    private static let attachedLeadingPunctuation: Set<Character> = [
        ",", ".", "!", "?", ":", ";", ")", "]", "}", "»"
    ]

    public static func shouldPrependLeadingSpace(
        cursorContext: CursorPrecedingContext,
        continuingPreviousSessionInSameApp: Bool
    ) -> Bool {
        switch cursorContext {
        case .startOfField:
            return false
        case .character(let prev):
            return !prev.isWhitespace && !prev.isNewline && !openingCharacters.contains(prev)
        case .unavailable:
            return continuingPreviousSessionInSameApp
        }
    }

    public static func formatSegment(_ raw: String, needsLeadingSpace: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard needsLeadingSpace else { return trimmed }
        if let first = trimmed.first, attachedLeadingPunctuation.contains(first) {
            return trimmed
        }
        return " " + trimmed
    }
}
