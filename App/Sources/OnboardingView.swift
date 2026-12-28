import PurrCore
import SwiftUI

struct OnboardingView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var didRequestAccessibility = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Purr Setup")
                        .font(.title2.bold())
                    Text("Offline macOS dictation powered by TinyASR")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("1. macOS Permissions")
                    .font(.headline)

                PermissionRow(
                    title: "Microphone",
                    subtitle: "Capture voice locally on your Mac",
                    granted: model.permissionStatus.microphone,
                    actionTitle: "Allow",
                    action: model.requestMicrophone
                )

                PermissionRow(
                    title: "Accessibility",
                    subtitle: "Detect solo Right ⌘ tap and insert text at your cursor",
                    granted: model.permissionStatus.accessibility,
                    actionTitle: didRequestAccessibility ? "Open Settings" : "Allow",
                    action: {
                        didRequestAccessibility = true
                        model.requestAccessibility()
                    }
                )
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("2. Offline Speech Model (RU + EN)")
                    .font(.headline)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TinyASR en-ru-uk + Silero VAD + Voice Auto-ID (~41 MB)")
                            .font(.subheadline.weight(.medium))
                        Text("Stored in ~/Library/Application Support/Purr/models")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    if model.modelsReady {
                        Label("Ready", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.subheadline.weight(.medium))
                    } else if case .downloadingModels(let progress) = model.dictationState {
                        ProgressView(value: progress.fractionCompleted)
                            .frame(width: 110)
                    } else {
                        Button("Download") {
                            model.downloadModels()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if case .downloadingModels(let progress) = model.dictationState {
                    Text("Downloading \(progress.currentFile)… \(Int((progress.fractionCompleted * 100).rounded()))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if case .error(let msg) = model.dictationState {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Spacer()

            HStack {
                Text("Tip: Tap Right ⌘ quickly to start or stop dictation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") {
                    model.refreshPermissions()
                }
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.needsSetup)
            }
        }
        .padding(22)
        .frame(width: 470, height: 420)
        .onAppear {
            model.refreshPermissions()
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let subtitle: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(granted ? .green : .secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !granted {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
    }
}
