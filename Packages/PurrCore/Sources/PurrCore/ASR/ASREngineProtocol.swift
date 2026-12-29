import Foundation

/// High-level streaming transcript events emitted by an ASR engine.
public enum ASRStreamEvent: Equatable, Sendable {
    /// Updated open hypothesis for the currently spoken utterance (may still change).
    case partial(String)
    /// A stabilized/finalized utterance segment (e.g., after a VAD pause or end-of-turn).
    case committed(String)
}

/// Protocol abstracting the underlying speech recognition engine (implemented by `TinyASREngine`).
public protocol ASREngine: Sendable {
    var isLoaded: Bool { get async }
    func load(paths: ModelPaths) async throws
    func loadLIDIfAvailable(paths: ModelPaths) async
    func startSession(language: ResolvedLanguage) async throws
    func pushAudio(_ samples: [Float]) async throws -> [ASRStreamEvent]
    func finishSession() async throws -> [ASRStreamEvent]
    func cancelSession() async
    func detectLanguage(samples: [Float], minSpeechSamples: Int) async -> LanguageDetectionResult?
}

/// Audio chunk emitted by `AudioCaptureProvider`.
public struct AudioChunk: Sendable {
    public let samples: [Float]
    public let rmsLevel: Float

    public init(samples: [Float], rmsLevel: Float) {
        self.samples = samples
        self.rmsLevel = rmsLevel
    }
}

public protocol AudioCaptureProvider: Sendable {
    func startCapture() async throws -> AsyncStream<AudioChunk>
    func stopCapture() async
}

@MainActor
public protocol FocusProvider: AnyObject {
    func currentFocusContext() -> FocusContext
    func precedingCharacterContext() -> CursorPrecedingContext
}

public extension FocusProvider {
    func precedingCharacterContext() -> CursorPrecedingContext {
        .unavailable
    }
}

@MainActor
public protocol LanguageResolving: AnyObject {
    func resolveLanguage(for mode: LanguageMode) -> ResolvedLanguage
}

@MainActor
public protocol SoundFeedbackPlaying: AnyObject {
    func playStartSound()
    func playStopSound()
}
