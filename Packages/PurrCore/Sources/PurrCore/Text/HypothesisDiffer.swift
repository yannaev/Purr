import Foundation

/// Represents the minimal in-place edit needed to transform the previously typed text
/// at the cursor into the new hypothesis text.
public struct TextEdit: Equatable, Sendable {
    public let backspaces: Int
    public let insertText: String

    public init(backspaces: Int, insertText: String) {
        self.backspaces = backspaces
        self.insertText = insertText
    }

    public var isEmpty: Bool {
        backspaces == 0 && insertText.isEmpty
    }
}

/// Computes minimal live-rewrite edits (`Backspace` count + Unicode insertion string)
/// between consecutive ASR hypotheses for the current active utterance.
///
/// Key safety invariants:
/// 1. Normalizes all strings to NFC so Cyrillic characters like `й` / `ё` never split
///    into multi-scalar combining marks that misalign Backspace counts.
/// 2. Diffs by Swift `Character` (extended grapheme clusters) to match macOS Backspace semantics.
/// 3. Enforces a `maxSafeBackspaces` cap so a malformed or wildly different hypothesis
///    never wipes out a huge block of user text.
public struct HypothesisDiffer: Sendable {
    public let maxSafeBackspaces: Int
    public private(set) var committedText: String = ""

    public init(maxSafeBackspaces: Int = 120) {
        self.maxSafeBackspaces = maxSafeBackspaces
    }

    /// Resets the diff anchor (call on session start, utterance commit, or focus change).
    public mutating func resetAnchor() {
        committedText = ""
    }

    /// Computes the minimal `TextEdit` from the previously emitted text to `nextHypothesis`
    /// and advances internal state.
    public mutating func diff(to nextHypothesis: String) -> TextEdit {
        let current = committedText.precomposedStringWithCanonicalMapping
        let target = nextHypothesis.precomposedStringWithCanonicalMapping

        if current == target {
            return TextEdit(backspaces: 0, insertText: "")
        }

        let currentChars = Array(current)
        let targetChars = Array(target)

        let minCount = min(currentChars.count, targetChars.count)
        var commonPrefixLength = 0
        while commonPrefixLength < minCount && currentChars[commonPrefixLength] == targetChars[commonPrefixLength] {
            commonPrefixLength += 1
        }

        let rawBackspaces = currentChars.count - commonPrefixLength
        let insertSuffix = String(targetChars[commonPrefixLength...])

        if rawBackspaces > maxSafeBackspaces {
            // Safety guard: refuse to issue an excessive burst of Backspaces.
            // Reset anchor to the new target and append only if non-empty, or no-op deletion.
            committedText = target
            return TextEdit(backspaces: 0, insertText: "")
        }

        committedText = target
        return TextEdit(backspaces: rawBackspaces, insertText: insertSuffix)
    }
}
