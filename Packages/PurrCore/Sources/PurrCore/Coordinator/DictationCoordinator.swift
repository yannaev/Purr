import Foundation
import OSLog

/// Central coordinator orchestrating hotkey toggles, model availability, audio capture,
/// TinyASR inference, optimistic RU->EN voice auto-detection via TinyLID, live/fallback
/// output delivery, Enter-to-stop handling, and observable UI state.
@MainActor
public final class DictationCoordinator {
    private static let logger = Logger(subsystem: "com.purr.dictation", category: "Coordinator")

    // Auto-detect thresholds (16 kHz mono Float32 PCM).
    private static let autoDetectTriggerSamples = 20_800 // ~1.3s buffered audio
    private static let autoDetectRecheckStep = 8_000     // recheck every 0.5s if user hasn't spoken yet
    private static let autoDetectMaxBufferSamples = 64_000 // cap at 4.0s
    private static let autoDetectMinSpeechLive = 8_800   // ~0.55s actual speech mid-stream
    private static let autoDetectMinSpeechOnStop = 5_600 // ~0.35s actual speech for short phrases
    private static let englishSwitchConfidenceThreshold: Float = 0.72

    public private(set) var state: DictationState = .idle {
        didSet {
            onStateChange?(state)
        }
    }

    public var languageMode: LanguageMode = .autoVoice
    public var outputMode: OutputMode = .liveRewrite
    public var soundFeedbackEnabled: Bool = true
    public var stopOnEnterEnabled: Bool = true
    public var onStateChange: ((DictationState) -> Void)?

    private let modelManager: ModelManager
    private let asrEngine: any ASREngine
    private let audioCapture: any AudioCaptureProvider
    private let liveOutputSink: any DictationOutputSink
    private let pasteOutputSink: any DictationOutputSink
    private let focusProvider: any FocusProvider
    private let languageResolver: any LanguageResolving
    private let soundFeedback: any SoundFeedbackPlaying

    private var activeSink: (any DictationOutputSink)?
    private var streamingTask: Task<Void, Never>?
    private var activeLanguage: ResolvedLanguage = .russian
    private var accumulatedSessionText: String = ""
    private var currentUtteranceText: String = ""
    private var hasCommittedUtterance: Bool = false
    private var needsLeadingSpaceForFirstUtterance: Bool = false

    // Fallback continuation tracker for apps where AXSelectedTextRange is unavailable (e.g., Terminal / Electron).
    private var lastCompletedFocus: FocusContext?
    private var lastCompletedEndedWithAttachableText: Bool = false

    // Optimistic RU -> EN voice auto-detect state for `.autoVoice` mode.
    private var isAutoVoiceSession: Bool = false
    private var hasLockedAutoLanguage: Bool = false
    private var autoDetectBuffer: [Float] = []
    private var nextAutoDetectSampleThreshold: Int = autoDetectTriggerSamples

    public init(
        modelManager: ModelManager,
        asrEngine: any ASREngine,
        audioCapture: any AudioCaptureProvider,
        liveOutputSink: any DictationOutputSink,
        pasteOutputSink: any DictationOutputSink,
        focusProvider: any FocusProvider,
        languageResolver: any LanguageResolving,
        soundFeedback: any SoundFeedbackPlaying
    ) {
        self.modelManager = modelManager
        self.asrEngine = asrEngine
        self.audioCapture = audioCapture
        self.liveOutputSink = liveOutputSink
        self.pasteOutputSink = pasteOutputSink
        self.focusProvider = focusProvider
        self.languageResolver = languageResolver
        self.soundFeedback = soundFeedback
    }

    public func toggleDictation() async {
        switch state {
        case .idle, .error:
            await startDictation()
        case .listening:
            await stopDictation()
        case .downloadingModels, .loadingEngine, .finalizing:
            Self.logger.debug("Ignoring toggle while in transitional state.")
        }
    }

    /// Called whenever the user presses a physical key or clicks the mouse so the fallback
    /// continuation heuristic never prepends a stray space after manual navigation or editing.
    public func noteUserInputActivity() {
        lastCompletedFocus = nil
        lastCompletedEndedWithAttachableText = false
    }

    /// Stops dictation immediately when the user presses Enter to submit a message.
    /// Does NOT emit trailing Backspaces or second-pass edits into the already-submitted field.
    public func handleEnterKeyPressed() async {
        noteUserInputActivity()
        guard stopOnEnterEnabled else { return }
        guard case .listening = state else { return }

        Self.logger.info("Enter pressed during dictation; stopping cleanly without trailing edits.")

        await audioCapture.stopCapture()
        streamingTask?.cancel()
        await streamingTask?.value
        streamingTask = nil

        await asrEngine.cancelSession()
        // Reset sink anchor without posting any more CGEvents or pasting after Enter.
        try? await activeSink?.endSession(finalText: nil)
        activeSink = nil
        resetAutoDetectBuffer()

        if soundFeedbackEnabled {
            soundFeedback.playStopSound()
        }

        state = .idle
    }

    public func downloadModels() async {
        switch state {
        case .idle, .error:
            break
        case .downloadingModels, .loadingEngine, .listening, .finalizing:
            return
        }

        state = .downloadingModels(
            ModelDownloadProgress(currentFile: "Preparing…", fractionCompleted: 0, bytesCompleted: 0, totalBytes: 0)
        )

        do {
            let paths = try await modelManager.ensureModelsDownloaded { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.state = .downloadingModels(progress)
                }
            }
            state = .loadingEngine
            try await asrEngine.load(paths: paths)
            state = .idle
        } catch {
            Self.logger.error("Model setup failed: \(error.localizedDescription)")
            state = .error(error.localizedDescription)
        }
    }

    public func preloadEngineIfAvailable() async {
        guard await modelManager.areModelsReady() else { return }
        if !(await asrEngine.isLoaded) {
            state = .loadingEngine
            do {
                let paths = await modelManager.modelPaths()
                try await asrEngine.load(paths: paths)
                state = .idle
            } catch {
                Self.logger.error("Engine preload failed: \(error.localizedDescription)")
                state = .error(error.localizedDescription)
                return
            }
        }

        // Silently fetch the small ~4 MB tinylid.bin in the background if missing for existing users.
        if !(await modelManager.isLIDModelReady()) {
            do {
                let paths = try await modelManager.ensureLIDModelDownloaded()
                await asrEngine.loadLIDIfAvailable(paths: paths)
            } catch {
                Self.logger.warning("Background TinyLID download failed (falling back to Russian default): \(error.localizedDescription)")
            }
        }
    }

    public func startDictation() async {
        guard !state.isActive else { return }

        do {
            let ready = await modelManager.areModelsReady()
            guard ready else {
                throw PurrError.modelsNotDownloaded
            }

            if !(await asrEngine.isLoaded) {
                state = .loadingEngine
                let paths = await modelManager.modelPaths()
                try await asrEngine.load(paths: paths)
            }

            isAutoVoiceSession = (languageMode == .autoVoice)
            hasLockedAutoLanguage = !isAutoVoiceSession
            autoDetectBuffer.removeAll(keepingCapacity: true)
            nextAutoDetectSampleThreshold = Self.autoDetectTriggerSamples

            let initialLanguage: ResolvedLanguage = isAutoVoiceSession
                ? .russian
                : languageResolver.resolveLanguage(for: languageMode)

            activeLanguage = initialLanguage
            accumulatedSessionText = ""
            currentUtteranceText = ""
            hasCommittedUtterance = false

            let sink: any DictationOutputSink = (outputMode == .liveRewrite) ? liveOutputSink : pasteOutputSink
            activeSink = sink

            let startFocus = focusProvider.currentFocusContext()
            let continuingPreviousInSameApp = lastCompletedEndedWithAttachableText
                && lastCompletedFocus?.appPID == startFocus.appPID
                && startFocus.appPID > 0
            let cursorContext = focusProvider.precedingCharacterContext()
            needsLeadingSpaceForFirstUtterance = LeadingSpacePolicy.shouldPrependLeadingSpace(
                cursorContext: cursorContext,
                continuingPreviousSessionInSameApp: continuingPreviousInSameApp
            )
            lastCompletedFocus = nil
            lastCompletedEndedWithAttachableText = false

            await sink.beginSession(context: startFocus)

            try await asrEngine.startSession(language: initialLanguage)
            let audioStream = try await audioCapture.startCapture()

            if soundFeedbackEnabled {
                soundFeedback.playStartSound()
            }

            state = .listening(language: initialLanguage, audioLevel: 0, previewText: "")

            streamingTask = Task { [weak self] in
                await self?.consumeAudioStream(audioStream)
            }
        } catch {
            Self.logger.error("Failed to start dictation: \(error.localizedDescription)")
            await audioCapture.stopCapture()
            await asrEngine.cancelSession()
            activeSink = nil
            resetAutoDetectBuffer()
            state = .error(error.localizedDescription)
        }
    }

    public func stopDictation() async {
        guard case .listening(let language, _, _) = state else { return }

        state = .finalizing(language: language)
        await audioCapture.stopCapture()

        // Wait for the audio stream consumer loop to drain remaining buffered chunks.
        await streamingTask?.value
        streamingTask = nil

        do {
            // Handle short English phrases (< 1.3s) where mid-stream LID hadn't triggered yet.
            if isAutoVoiceSession && !hasLockedAutoLanguage && !hasCommittedUtterance && !autoDetectBuffer.isEmpty {
                if let detected = await asrEngine.detectLanguage(
                    samples: autoDetectBuffer,
                    minSpeechSamples: Self.autoDetectMinSpeechOnStop
                ), detected.language == .english && detected.confidence >= Self.englishSwitchConfidenceThreshold {
                    Self.logger.info("Short utterance detected as English (p=\(detected.confidence)); re-decoding in EN.")
                    activeLanguage = .english
                    hasLockedAutoLanguage = true
                    state = .finalizing(language: .english)

                    try await asrEngine.startSession(language: .english)
                    let replayedEvents = try await asrEngine.pushAudio(autoDetectBuffer)
                    try await handleASREvents(replayedEvents)
                }
            }

            let finalEvents = try await asrEngine.finishSession()
            try await handleASREvents(finalEvents)

            let finalSessionText = composedPreviewText()
            try await activeSink?.endSession(finalText: finalSessionText.isEmpty ? nil : finalSessionText)

            if !finalSessionText.isEmpty {
                lastCompletedFocus = focusProvider.currentFocusContext()
                if let lastChar = finalSessionText.last {
                    lastCompletedEndedWithAttachableText = !lastChar.isWhitespace && !lastChar.isNewline
                } else {
                    lastCompletedEndedWithAttachableText = false
                }
            } else {
                lastCompletedFocus = nil
                lastCompletedEndedWithAttachableText = false
            }

            if soundFeedbackEnabled {
                soundFeedback.playStopSound()
            }

            activeSink = nil
            resetAutoDetectBuffer()
            state = .idle
        } catch {
            Self.logger.error("Failed while finalizing dictation: \(error.localizedDescription)")
            await asrEngine.cancelSession()
            activeSink = nil
            resetAutoDetectBuffer()
            state = .error(error.localizedDescription)
        }
    }

    private func consumeAudioStream(_ stream: AsyncStream<AudioChunk>) async {
        var pendingSamples: [Float] = []
        pendingSamples.reserveCapacity(3200)
        let minPushSamples = 1600 // ~100ms @ 16 kHz

        for await chunk in stream {
            if Task.isCancelled { break }

            if case .listening(_, _, let preview) = state {
                state = .listening(language: activeLanguage, audioLevel: chunk.rmsLevel, previewText: preview)
            }

            pendingSamples.append(contentsOf: chunk.samples)
            if pendingSamples.count >= minPushSamples {
                let batch = pendingSamples
                pendingSamples.removeAll(keepingCapacity: true)
                do {
                    try await processAudioBatch(batch)
                } catch {
                    if Task.isCancelled { return }
                    Self.logger.error("ASR push error: \(error.localizedDescription)")
                    state = .error(error.localizedDescription)
                    await audioCapture.stopCapture()
                    return
                }
            }
        }

        // Flush any remaining tail samples unless cancelled (e.g., stopped via Enter).
        if !Task.isCancelled && !pendingSamples.isEmpty {
            do {
                try await processAudioBatch(pendingSamples)
            } catch {
                Self.logger.error("ASR tail push error: \(error.localizedDescription)")
            }
        }
    }

    private func processAudioBatch(_ batch: [Float]) async throws {
        if Task.isCancelled { return }

        if isAutoVoiceSession && !hasLockedAutoLanguage {
            if autoDetectBuffer.count < Self.autoDetectMaxBufferSamples {
                let remaining = Self.autoDetectMaxBufferSamples - autoDetectBuffer.count
                autoDetectBuffer.append(contentsOf: batch.prefix(remaining))
            }

            if autoDetectBuffer.count >= nextAutoDetectSampleThreshold {
                if let detected = await asrEngine.detectLanguage(
                    samples: autoDetectBuffer,
                    minSpeechSamples: Self.autoDetectMinSpeechLive
                ) {
                    hasLockedAutoLanguage = true
                    if detected.language == .english && detected.confidence >= Self.englishSwitchConfidenceThreshold && !hasCommittedUtterance {
                        Self.logger.info("TinyLID switched live session RU -> EN (p=\(detected.confidence)).")
                        let replay = autoDetectBuffer
                        autoDetectBuffer.removeAll(keepingCapacity: false)

                        activeLanguage = .english
                        try await asrEngine.startSession(language: .english)
                        let events = try await asrEngine.pushAudio(replay)
                        if !Task.isCancelled {
                            try await handleASREvents(events)
                            if case .listening(_, let level, _) = state {
                                state = .listening(language: .english, audioLevel: level, previewText: composedPreviewText())
                            }
                        }
                        return
                    } else {
                        autoDetectBuffer.removeAll(keepingCapacity: false)
                    }
                } else if autoDetectBuffer.count >= Self.autoDetectMaxBufferSamples {
                    hasLockedAutoLanguage = true
                    autoDetectBuffer.removeAll(keepingCapacity: false)
                } else {
                    nextAutoDetectSampleThreshold = min(
                        Self.autoDetectMaxBufferSamples,
                        autoDetectBuffer.count + Self.autoDetectRecheckStep
                    )
                }
            }
        }

        let events = try await asrEngine.pushAudio(batch)
        if !Task.isCancelled {
            try await handleASREvents(events)
        }
    }

    private func handleASREvents(_ events: [ASRStreamEvent]) async throws {
        guard !events.isEmpty else { return }
        let currentFocus = focusProvider.currentFocusContext()

        for event in events {
            switch event {
            case .partial(let text):
                let formatted = formatUtteranceSegment(text)
                currentUtteranceText = formatted
                try await activeSink?.applyHypothesis(formatted, isFinal: false, currentFocus: currentFocus)

            case .committed(let text):
                let formatted = formatUtteranceSegment(text)
                try await activeSink?.applyHypothesis(formatted, isFinal: true, currentFocus: currentFocus)
                if !formatted.isEmpty {
                    accumulatedSessionText += formatted
                    hasCommittedUtterance = true
                }
                currentUtteranceText = ""
                await activeSink?.commitUtteranceBoundary()
            }
        }

        if case .listening(_, let level, _) = state {
            state = .listening(language: activeLanguage, audioLevel: level, previewText: composedPreviewText())
        }
    }

    private func formatUtteranceSegment(_ raw: String) -> String {
        let needsLeadingSpace = hasCommittedUtterance || needsLeadingSpaceForFirstUtterance
        return LeadingSpacePolicy.formatSegment(raw, needsLeadingSpace: needsLeadingSpace)
    }

    private func composedPreviewText() -> String {
        accumulatedSessionText + currentUtteranceText
    }

    private func resetAutoDetectBuffer() {
        autoDetectBuffer.removeAll(keepingCapacity: false)
        isAutoVoiceSession = false
        hasLockedAutoLanguage = false
    }
}
