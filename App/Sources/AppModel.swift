import AppKit
import Foundation
import Observation
import OSLog
import PurrCore
import PurrMacOS
import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class AppModel {
    private static let logger = Logger(subsystem: "com.purr.dictation", category: "AppModel")

    private enum DefaultsKey {
        static let languageMode = "purr.languageMode.v2"
        static let outputMode = "purr.outputMode"
        static let soundFeedback = "purr.soundFeedbackEnabled"
        static let stopOnEnter = "purr.stopOnEnterEnabled"
    }

    var dictationState: DictationState = .idle
    var permissionStatus: PermissionStatus = PermissionStatus(microphone: false, accessibility: false)
    var modelsReady: Bool = false
    var hotkeyActive: Bool = false
    var hotkeyError: String?

    var languageMode: LanguageMode {
        didSet {
            UserDefaults.standard.set(languageMode.rawValue, forKey: DefaultsKey.languageMode)
            coordinator.languageMode = languageMode
        }
    }

    var outputMode: OutputMode {
        didSet {
            UserDefaults.standard.set(outputMode.rawValue, forKey: DefaultsKey.outputMode)
            coordinator.outputMode = outputMode
        }
    }

    var soundFeedbackEnabled: Bool {
        didSet {
            UserDefaults.standard.set(soundFeedbackEnabled, forKey: DefaultsKey.soundFeedback)
            coordinator.soundFeedbackEnabled = soundFeedbackEnabled
        }
    }

    var stopOnEnterEnabled: Bool {
        didSet {
            UserDefaults.standard.set(stopOnEnterEnabled, forKey: DefaultsKey.stopOnEnter)
            coordinator.stopOnEnterEnabled = stopOnEnterEnabled
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                Self.logger.error("Failed to update Launch at Login: \(error.localizedDescription)")
            }
        }
    }

    let permissionsManager = PermissionsManager()

    private let modelManager = ModelManager()
    private let asrEngine = TinyASREngine()
    private let audioCapture = AudioCaptureService()
    private let liveSink = LiveCursorRewriter()
    private let pasteSink = ClipboardPasteSink()
    private let focusProvider = MacOSFocusProvider()
    private let languageResolver = MacOSLanguageResolver()
    private let soundFeedback = MacOSSoundFeedback()
    private let hotkeyMonitor = GlobalHotkeyMonitor()
    private let coordinator: DictationCoordinator
    private let floatingIndicator = FloatingIndicatorController()

    private var permissionPollTask: Task<Void, Never>?
    private var hasBootstrapped: Bool = false

    init() {
        let savedLang = UserDefaults.standard.string(forKey: DefaultsKey.languageMode)
            .flatMap(LanguageMode.init(rawValue:)) ?? .autoVoice
        let savedOutput = UserDefaults.standard.string(forKey: DefaultsKey.outputMode)
            .flatMap(OutputMode.init(rawValue:)) ?? .liveRewrite
        let savedSound = UserDefaults.standard.object(forKey: DefaultsKey.soundFeedback) as? Bool ?? true
        let savedStopOnEnter = UserDefaults.standard.object(forKey: DefaultsKey.stopOnEnter) as? Bool ?? true

        self.languageMode = savedLang
        self.outputMode = savedOutput
        self.soundFeedbackEnabled = savedSound
        self.stopOnEnterEnabled = savedStopOnEnter

        self.coordinator = DictationCoordinator(
            modelManager: modelManager,
            asrEngine: asrEngine,
            audioCapture: audioCapture,
            liveOutputSink: liveSink,
            pasteOutputSink: pasteSink,
            focusProvider: focusProvider,
            languageResolver: languageResolver,
            soundFeedback: soundFeedback
        )

        self.coordinator.languageMode = savedLang
        self.coordinator.outputMode = savedOutput
        self.coordinator.soundFeedbackEnabled = savedSound
        self.coordinator.stopOnEnterEnabled = savedStopOnEnter

        self.coordinator.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.dictationState = newState
            self.updateFloatingIndicator(for: newState)
        }

        // Eagerly check permissions & start Right ⌘ monitor on launch (do not wait for menu click).
        self.modelsReady = Self.quickCheckModelsOnDisk(directory: modelManager.modelsDirectory)
        self.refreshPermissions()

        Task { @MainActor [weak self] in
            await self?.bootstrap()
        }
    }

    func bootstrap() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        refreshPermissions()
        modelsReady = await modelManager.areModelsReady()

        if permissionStatus.accessibility {
            startHotkeyMonitorIfNeeded()
        }

        if modelsReady {
            await coordinator.preloadEngineIfAvailable()
        }

        startPermissionPolling()
    }

    private static func quickCheckModelsOnDisk(directory: URL) -> Bool {
        let fm = FileManager.default
        let asr = directory.appendingPathComponent(ModelManager.defaultASRModel.localFilename)
        let vad = directory.appendingPathComponent(ModelManager.defaultVADModel.localFilename)
        return fm.fileExists(atPath: asr.path) && fm.fileExists(atPath: vad.path)
    }

    var needsSetup: Bool {
        !permissionStatus.allGranted || !modelsReady
    }

    var menuBarSymbolName: String {
        switch dictationState {
        case .listening:
            return "waveform.circle.fill"
        case .finalizing, .loadingEngine:
            return "ellipsis.circle"
        case .downloadingModels:
            return "arrow.down.circle"
        case .error:
            return "exclamationmark.triangle"
        case .idle:
            return needsSetup ? "mic.slash" : "mic.fill"
        }
    }

    var statusSummary: String {
        switch dictationState {
        case .idle:
            if !permissionStatus.allGranted {
                return "Permissions needed"
            }
            if !modelsReady {
                return "Models not downloaded"
            }
            return hotkeyActive ? "Ready — Tap Right ⌘" : "Ready (Hotkey paused)"
        case .downloadingModels(let progress):
            let pct = Int((progress.fractionCompleted * 100).rounded())
            return "Downloading \(progress.currentFile) (\(pct)%)"
        case .loadingEngine:
            return "Loading TinyASR…"
        case .listening(let lang, _, _):
            return "Listening (\(lang.badge))…"
        case .finalizing(let lang):
            return "Finishing (\(lang.badge))…"
        case .error(let message):
            return "Error: \(message)"
        }
    }

    func toggleDictation() {
        Task {
            refreshPermissions()
            guard permissionStatus.microphone else {
                dictationState = .error("Microphone permission required.")
                return
            }
            guard permissionStatus.accessibility else {
                dictationState = .error("Accessibility permission required to type at cursor.")
                return
            }
            await coordinator.toggleDictation()
        }
    }

    func downloadModels() {
        Task {
            await coordinator.downloadModels()
            modelsReady = await modelManager.areModelsReady()
        }
    }

    func refreshPermissions() {
        permissionStatus = permissionsManager.currentStatus()
        if permissionStatus.accessibility && !hotkeyActive {
            startHotkeyMonitorIfNeeded()
        }
    }

    func requestMicrophone() {
        Task {
            _ = await permissionsManager.requestMicrophoneAccess()
            refreshPermissions()
        }
    }

    func requestAccessibility() {
        permissionsManager.requestAccessibilityAccess()
        refreshPermissions()
    }

    func startHotkeyMonitorIfNeeded() {
        guard !hotkeyActive else { return }
        do {
            try hotkeyMonitor.start(
                onToggle: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.toggleDictation()
                    }
                },
                onStopOnEnter: { [weak self] in
                    Task { @MainActor [weak self] in
                        await self?.coordinator.handleEnterKeyPressed()
                    }
                },
                onUserInputActivity: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.coordinator.noteUserInputActivity()
                    }
                }
            )
            hotkeyActive = true
            hotkeyError = nil
        } catch {
            hotkeyActive = false
            hotkeyError = error.localizedDescription
            Self.logger.warning("Could not start global hotkey monitor: \(error.localizedDescription)")
        }
    }

    private func startPermissionPolling() {
        permissionPollTask?.cancel()
        permissionPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { break }
                if !self.permissionStatus.allGranted || !self.hotkeyActive {
                    self.refreshPermissions()
                }
            }
        }
    }

    private func updateFloatingIndicator(for state: DictationState) {
        switch state {
        case .listening(let language, let level, let preview):
            let showText = (outputMode == .pasteOnStop) ? preview : ""
            floatingIndicator.show(
                languageBadge: language.badge,
                audioLevel: level,
                statusText: nil,
                previewText: showText
            )
        case .finalizing(let language):
            floatingIndicator.show(
                languageBadge: language.badge,
                audioLevel: 0.1,
                statusText: "Finalizing…",
                previewText: ""
            )
        case .loadingEngine:
            floatingIndicator.show(
                languageBadge: "…",
                audioLevel: 0.0,
                statusText: "Loading model…",
                previewText: ""
            )
        case .idle, .downloadingModels, .error:
            floatingIndicator.hide()
        }
    }
}
