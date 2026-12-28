import Foundation

/// Abstraction over how ASR text updates are delivered to the user's cursor.
/// Decouples TinyASR and audio capture from whether text is rewritten live in place
/// or buffered in a HUD and pasted on stop.
public protocol DictationOutputSink: Sendable {
    func beginSession(context: FocusContext) async
    func applyHypothesis(_ text: String, isFinal: Bool, currentFocus: FocusContext) async throws
    func commitUtteranceBoundary() async
    func endSession(finalText: String?) async throws
}
