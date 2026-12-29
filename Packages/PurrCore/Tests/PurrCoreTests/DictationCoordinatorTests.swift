import Foundation
import Testing
@testable import PurrCore

private actor MockASREngine: ASREngine {
    var isLoaded: Bool = false
    var startedLanguages: [ResolvedLanguage] = []
    var pushResponses: [[ASRStreamEvent]] = []
    var finishResponse: [ASRStreamEvent] = []
    var detectedLanguageResult: LanguageDetectionResult?
    var finishCallCount = 0
    var cancelCallCount = 0
    private var pushIndex = 0

    func setResponses(
        push: [[ASRStreamEvent]],
        finish: [ASRStreamEvent],
        detected: LanguageDetectionResult? = nil
    ) {
        self.pushResponses = push
        self.finishResponse = finish
        self.detectedLanguageResult = detected
        self.pushIndex = 0
    }

    func load(paths: ModelPaths) async throws {
        isLoaded = true
    }

    func loadLIDIfAvailable(paths: ModelPaths) async {}

    func startSession(language: ResolvedLanguage) async throws {
        startedLanguages.append(language)
    }

    func pushAudio(_ samples: [Float]) async throws -> [ASRStreamEvent] {
        guard pushIndex < pushResponses.count else { return [] }
        let res = pushResponses[pushIndex]
        pushIndex += 1
        return res
    }

    func finishSession() async throws -> [ASRStreamEvent] {
        finishCallCount += 1
        return finishResponse
    }

    func cancelSession() async {
        cancelCallCount += 1
    }

    func detectLanguage(samples: [Float], minSpeechSamples: Int) async -> LanguageDetectionResult? {
        detectedLanguageResult
    }
}

private final class MockAudioCapture: AudioCaptureProvider, @unchecked Sendable {
    private var continuation: AsyncStream<AudioChunk>.Continuation?

    func startCapture() async throws -> AsyncStream<AudioChunk> {
        let (stream, cont) = AsyncStream<AudioChunk>.makeStream()
        self.continuation = cont
        return stream
    }

    func emit(samples: [Float], rms: Float = 0.5) {
        continuation?.yield(AudioChunk(samples: samples, rmsLevel: rms))
    }

    func stopCapture() async {
        continuation?.finish()
        continuation = nil
    }
}

private actor MockOutputSink: DictationOutputSink {
    var beganWithFocus: FocusContext?
    var appliedHypotheses: [(String, Bool)] = []
    var boundaryCount: Int = 0
    var endedFinalText: String?

    func beginSession(context: FocusContext) async {
        beganWithFocus = context
    }

    func applyHypothesis(_ text: String, isFinal: Bool, currentFocus: FocusContext) async throws {
        appliedHypotheses.append((text, isFinal))
    }

    func commitUtteranceBoundary() async {
        boundaryCount += 1
    }

    func endSession(finalText: String?) async throws {
        endedFinalText = finalText
    }
}

@MainActor
private final class MockFocusProvider: FocusProvider {
    var focus = FocusContext(appPID: 1001, bundleIdentifier: "com.apple.Notes")
    var precedingContext: CursorPrecedingContext = .startOfField
    func currentFocusContext() -> FocusContext { focus }
    func precedingCharacterContext() -> CursorPrecedingContext { precedingContext }
}

@MainActor
private final class MockLanguageResolver: LanguageResolving {
    var resolved: ResolvedLanguage = .russian
    func resolveLanguage(for mode: LanguageMode) -> ResolvedLanguage { resolved }
}

@MainActor
private final class MockSoundFeedback: SoundFeedbackPlaying {
    var startCount = 0
    var stopCount = 0
    func playStartSound() { startCount += 1 }
    func playStopSound() { stopCount += 1 }
}

@Suite("DictationCoordinator")
@MainActor
struct DictationCoordinatorTests {
    private func makeDummyModelDir() throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dummy = Data(repeating: 0xAB, count: 2048)
        try dummy.write(to: tempDir.appendingPathComponent("en-ru-uk.tzf"))
        try dummy.write(to: tempDir.appendingPathComponent("silero_vad.onnx"))
        try dummy.write(to: tempDir.appendingPathComponent("tinylid.bin"))
        return tempDir
    }

    @Test("Start fails cleanly when models are not downloaded")
    func missingModelsProducesError() async throws {
        let emptyDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ModelManager(modelsDirectory: emptyDir)
        let coordinator = DictationCoordinator(
            modelManager: manager,
            asrEngine: MockASREngine(),
            audioCapture: MockAudioCapture(),
            liveOutputSink: MockOutputSink(),
            pasteOutputSink: MockOutputSink(),
            focusProvider: MockFocusProvider(),
            languageResolver: MockLanguageResolver(),
            soundFeedback: MockSoundFeedback()
        )

        await coordinator.startDictation()

        if case .error(let msg) = coordinator.state {
            #expect(msg.contains("not downloaded"))
        } else {
            Issue.record("Expected .error state, got \(coordinator.state)")
        }
    }

    @Test("Full live dictation lifecycle streams partials, commits, and finalizes on stop")
    func liveDictationLifecycle() async throws {
        let tempDir = try makeDummyModelDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = ModelManager(modelsDirectory: tempDir)
        let asr = MockASREngine()
        await asr.setResponses(
            push: [
                [.partial("Привет")],
                [.committed("Привет, мир!")]
            ],
            finish: [.committed("Как дела?")]
        )

        let audio = MockAudioCapture()
        let liveSink = MockOutputSink()
        let sounds = MockSoundFeedback()

        let coordinator = DictationCoordinator(
            modelManager: manager,
            asrEngine: asr,
            audioCapture: audio,
            liveOutputSink: liveSink,
            pasteOutputSink: MockOutputSink(),
            focusProvider: MockFocusProvider(),
            languageResolver: MockLanguageResolver(),
            soundFeedback: sounds
        )
        coordinator.languageMode = .russian

        await coordinator.toggleDictation()
        #expect(sounds.startCount == 1)

        audio.emit(samples: [Float](repeating: 0.1, count: 1600), rms: 0.4)
        audio.emit(samples: [Float](repeating: 0.1, count: 1600), rms: 0.5)
        try await Task.sleep(for: .milliseconds(50))

        await coordinator.toggleDictation()

        #expect(coordinator.state == .idle)
        #expect(sounds.stopCount == 1)

        let applied = await liveSink.appliedHypotheses
        #expect(applied.count == 3)
        #expect(applied[0] == ("Привет", false))
        #expect(applied[1] == ("Привет, мир!", true))
        #expect(applied[2] == (" Как дела?", true))

        let boundaries = await liveSink.boundaryCount
        #expect(boundaries == 2)

        let finalText = await liveSink.endedFinalText
        #expect(finalText == "Привет, мир! Как дела?")
    }

    @Test("Pressing Enter stops active dictation cleanly without trailing finish edits")
    func enterStopsWithoutTrailingEdits() async throws {
        let tempDir = try makeDummyModelDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = ModelManager(modelsDirectory: tempDir)
        let asr = MockASREngine()
        await asr.setResponses(
            push: [[.partial("Отправляю сообщение")]],
            finish: [.committed("Не должно появиться после Enter")]
        )

        let audio = MockAudioCapture()
        let liveSink = MockOutputSink()
        let sounds = MockSoundFeedback()

        let coordinator = DictationCoordinator(
            modelManager: manager,
            asrEngine: asr,
            audioCapture: audio,
            liveOutputSink: liveSink,
            pasteOutputSink: MockOutputSink(),
            focusProvider: MockFocusProvider(),
            languageResolver: MockLanguageResolver(),
            soundFeedback: sounds
        )
        coordinator.languageMode = .russian

        await coordinator.startDictation()
        audio.emit(samples: [Float](repeating: 0.1, count: 1600), rms: 0.4)
        try await Task.sleep(for: .milliseconds(40))

        await coordinator.handleEnterKeyPressed()

        #expect(coordinator.state == .idle)
        #expect(sounds.stopCount == 1)
        #expect(await asr.finishCallCount == 0)
        #expect(await asr.cancelCallCount == 1)
        #expect(await liveSink.endedFinalText == nil)
        let applied = await liveSink.appliedHypotheses
        #expect(applied.count == 1)
        #expect(applied[0] == ("Отправляю сообщение", false))
    }

    @Test("Auto voice mode optimistically starts in RU and hot-swaps to EN when TinyLID detects English")
    func autoVoiceHotSwapsToEnglish() async throws {
        let tempDir = try makeDummyModelDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = ModelManager(modelsDirectory: tempDir)
        let asr = MockASREngine()
        await asr.setResponses(
            push: [
                [.partial("My name is Alexander")]
            ],
            finish: [.committed("My name is Alexander.")],
            detected: LanguageDetectionResult(language: .english, confidence: 0.94)
        )

        let audio = MockAudioCapture()
        let liveSink = MockOutputSink()

        let coordinator = DictationCoordinator(
            modelManager: manager,
            asrEngine: asr,
            audioCapture: audio,
            liveOutputSink: liveSink,
            pasteOutputSink: MockOutputSink(),
            focusProvider: MockFocusProvider(),
            languageResolver: MockLanguageResolver(),
            soundFeedback: MockSoundFeedback()
        )
        coordinator.languageMode = .autoVoice

        await coordinator.startDictation()
        // Emit > 1.3s of audio in one batch to trigger mid-stream auto-detect hot-swap.
        audio.emit(samples: [Float](repeating: 0.1, count: 22_000), rms: 0.5)
        try await Task.sleep(for: .milliseconds(50))

        let started = await asr.startedLanguages
        #expect(started == [.russian, .english])

        if case .listening(let activeLang, _, _) = coordinator.state {
            #expect(activeLang == .english)
        } else {
            Issue.record("Expected .listening(.english), got \(coordinator.state)")
        }

        await coordinator.stopDictation()
        #expect(coordinator.state == .idle)
        #expect(await liveSink.endedFinalText == "My name is Alexander.")
    }

    @Test("Prepends leading space when starting right after a period via Accessibility")
    func prependsSpaceAfterPeriodViaAX() async throws {
        let tempDir = try makeDummyModelDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = ModelManager(modelsDirectory: tempDir)
        let asr = MockASREngine()
        await asr.setResponses(push: [[.partial("Потом")]], finish: [.committed("Потом.")])

        let audio = MockAudioCapture()
        let liveSink = MockOutputSink()
        let focus = MockFocusProvider()
        focus.precedingContext = .character(".")

        let coordinator = DictationCoordinator(
            modelManager: manager,
            asrEngine: asr,
            audioCapture: audio,
            liveOutputSink: liveSink,
            pasteOutputSink: MockOutputSink(),
            focusProvider: focus,
            languageResolver: MockLanguageResolver(),
            soundFeedback: MockSoundFeedback()
        )
        coordinator.languageMode = .russian

        await coordinator.startDictation()
        audio.emit(samples: [Float](repeating: 0.1, count: 1600), rms: 0.4)
        try await Task.sleep(for: .milliseconds(40))
        await coordinator.stopDictation()

        let applied = await liveSink.appliedHypotheses
        #expect(!applied.isEmpty)
        #expect(applied[0] == (" Потом", false))
        #expect(await liveSink.endedFinalText == " Потом.")
    }

    @Test("Prepends space when resuming immediately in same app without AX, and resets on user input")
    func fallbackContinuationWithoutAX() async throws {
        let tempDir = try makeDummyModelDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = ModelManager(modelsDirectory: tempDir)
        let asr = MockASREngine()
        let audio = MockAudioCapture()
        let liveSink = MockOutputSink()
        let focus = MockFocusProvider()
        focus.precedingContext = .unavailable

        let coordinator = DictationCoordinator(
            modelManager: manager,
            asrEngine: asr,
            audioCapture: audio,
            liveOutputSink: liveSink,
            pasteOutputSink: MockOutputSink(),
            focusProvider: focus,
            languageResolver: MockLanguageResolver(),
            soundFeedback: MockSoundFeedback()
        )
        coordinator.languageMode = .russian

        // Session 1: first dictation -> no leading space.
        await asr.setResponses(push: [], finish: [.committed("допустим.")])
        await coordinator.startDictation()
        await coordinator.stopDictation()
        #expect(await liveSink.endedFinalText == "допустим.")

        // Session 2: immediate resume in same app with no user clicks/keys -> prepends space!
        await asr.setResponses(push: [], finish: [.committed("Потом.")])
        await coordinator.startDictation()
        await coordinator.stopDictation()
        #expect(await liveSink.endedFinalText == " Потом.")

        // User clicks or types between sessions -> resets continuation, no leading space.
        coordinator.noteUserInputActivity()
        await asr.setResponses(push: [], finish: [.committed("Новая фраза.")])
        await coordinator.startDictation()
        await coordinator.stopDictation()
        #expect(await liveSink.endedFinalText == "Новая фраза.")
    }
}
