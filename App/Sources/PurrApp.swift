import AppKit
import PurrCore
import SwiftUI

@main
struct PurrApp: App {
    @State private var model = AppModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(model: model, openSetupWindow: {
                openWindow(id: "setup")
                NSApp.activate(ignoringOtherApps: true)
            })
        } label: {
            Image(systemName: model.menuBarSymbolName)
                .accessibilityLabel("Purr Dictation")
                .task {
                    await model.bootstrap()
                    if model.needsSetup {
                        openWindow(id: "setup")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
        }

        Window("Purr Setup", id: "setup") {
            OnboardingView(model: model)
        }
        .windowResizability(.contentSize)
    }
}

private struct MenuBarContentView: View {
    @Bindable var model: AppModel
    let openSetupWindow: () -> Void

    var body: some View {
        Text(model.statusSummary)
            .font(.caption)

        Divider()

        Button(model.dictationState.isActive ? "Stop Dictation (Right ⌘)" : "Start Dictation (Right ⌘)") {
            model.toggleDictation()
        }
        .disabled(!model.modelsReady || !model.permissionStatus.microphone || !model.permissionStatus.accessibility)

        Divider()

        Picker("Language", selection: $model.languageMode) {
            ForEach(LanguageMode.allCases) { mode in
                Text(mode.displayName).tag(mode)
            }
        }

        Picker("Text Delivery", selection: $model.outputMode) {
            ForEach(OutputMode.allCases) { mode in
                Text(mode.displayName).tag(mode)
            }
        }

        Divider()

        if !model.modelsReady {
            Button("Download Offline Models (~37 MB)…") {
                model.downloadModels()
            }
        }

        Button(model.needsSetup ? "Open Setup & Permissions…" : "Permissions & Models…") {
            openSetupWindow()
        }

        Toggle("Stop on Enter", isOn: $model.stopOnEnterEnabled)
        Toggle("Start / Stop Sounds", isOn: $model.soundFeedbackEnabled)
        Toggle("Launch at Login", isOn: $model.launchAtLogin)

        Divider()

        Button("Quit Purr") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
