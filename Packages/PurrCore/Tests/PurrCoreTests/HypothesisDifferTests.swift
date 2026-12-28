import Foundation
import Testing
@testable import PurrCore

@Suite("HypothesisDiffer")
struct HypothesisDifferTests {
    @Test("Appending words emits zero backspaces")
    func appendOnly() {
        var differ = HypothesisDiffer()

        let edit1 = differ.diff(to: "Привет")
        #expect(edit1 == TextEdit(backspaces: 0, insertText: "Привет"))

        let edit2 = differ.diff(to: "Привет мир")
        #expect(edit2 == TextEdit(backspaces: 0, insertText: " мир"))
    }

    @Test("Mid-word correction computes minimal backspaces and suffix")
    func midWordCorrection() {
        var differ = HypothesisDiffer()

        _ = differ.diff(to: "Привет, мир")
        let edit = differ.diff(to: "Привет, Мира!")
        #expect(edit == TextEdit(backspaces: 3, insertText: "Мира!"))
    }

    @Test("Russian NFC vs NFD normalization produces zero spurious backspaces")
    func cyrillicNormalizationStability() {
        var differ = HypothesisDiffer()

        // Decomposed 'й' (и + combining breve) and 'ё' (е + combining diaeresis)
        let nfd = "мой ёжик".decomposedStringWithCanonicalMapping
        let nfc = "мой ёжик".precomposedStringWithCanonicalMapping

        let e1 = differ.diff(to: nfd)
        #expect(e1 == TextEdit(backspaces: 0, insertText: nfc))

        let e2 = differ.diff(to: nfc + " спит")
        #expect(e2 == TextEdit(backspaces: 0, insertText: " спит"))
    }

    @Test("Safety cap prevents excessive backspace burst")
    func maxSafeBackspacesGuard() {
        var differ = HypothesisDiffer(maxSafeBackspaces: 5)

        _ = differ.diff(to: "1234567890")
        let edit = differ.diff(to: "abcdefghij")
        #expect(edit == TextEdit(backspaces: 0, insertText: ""))
        #expect(differ.committedText == "abcdefghij")
    }

    @Test("Reset anchor starts fresh without deleting prior utterance")
    func resetAnchor() {
        var differ = HypothesisDiffer()

        _ = differ.diff(to: "First sentence.")
        differ.resetAnchor()
        let edit = differ.diff(to: " Second sentence.")
        #expect(edit == TextEdit(backspaces: 0, insertText: " Second sentence."))
    }
}
