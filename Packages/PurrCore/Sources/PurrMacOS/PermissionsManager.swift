import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import PurrCore

public struct PermissionStatus: Equatable, Sendable {
    public let microphone: Bool
    public let accessibility: Bool

    public var allGranted: Bool {
        microphone && accessibility
    }

    public init(microphone: Bool, accessibility: Bool) {
        self.microphone = microphone
        self.accessibility = accessibility
    }
}

@MainActor
public final class PermissionsManager {
    private var didPromptAccessibility = false

    public init() {}

    public func currentStatus() -> PermissionStatus {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = AXIsProcessTrusted()
        return PermissionStatus(microphone: mic, accessibility: ax)
    }

    public func requestMicrophoneAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            openSystemSettings(pane: "Privacy_Microphone")
            return false
        @unknown default:
            return false
        }
    }

    public func requestAccessibilityAccess() {
        if !didPromptAccessibility {
            didPromptAccessibility = true
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        } else {
            openSystemSettings(pane: "Privacy_Accessibility")
        }
    }

    public func openSystemSettings(pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
public final class MacOSSoundFeedback: SoundFeedbackPlaying {
    private let startSound: NSSound?
    private let stopSound: NSSound?

    public init() {
        startSound = NSSound(named: NSSound.Name("Tink"))
        startSound?.volume = 0.35
        stopSound = NSSound(named: NSSound.Name("Pop"))
        stopSound?.volume = 0.35
    }

    public func playStartSound() {
        startSound?.stop()
        startSound?.play()
    }

    public func playStopSound() {
        stopSound?.stop()
        stopSound?.play()
    }
}
