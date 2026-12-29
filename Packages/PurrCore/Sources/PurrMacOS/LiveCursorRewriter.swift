import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import OSLog
import PurrCore

@MainActor
public final class MacOSFocusProvider: FocusProvider {
    public init() {}

    public func currentFocusContext() -> FocusContext {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return .unknown
        }
        return FocusContext(appPID: app.processIdentifier, bundleIdentifier: app.bundleIdentifier)
    }

    public func precedingCharacterContext() -> CursorPrecedingContext {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success, let focusedRef else {
            return .unavailable
        }

        // swiftlint:disable:next force_cast
        let element = focusedRef as! AXUIElement

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        ) == .success,
              let rangeRef,
              CFGetTypeID(rangeRef) == AXValueGetTypeID() else {
            return .unavailable
        }

        var cfRange = CFRange(location: 0, length: 0)
        // swiftlint:disable:next force_cast
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &cfRange) else {
            return .unavailable
        }

        if cfRange.location <= 0 {
            return .startOfField
        }

        // Fast path: query only the 1–2 UTF-16 code units before the caret (handles surrogate pairs cleanly
        // without copying large documents).
        let lookbackLen = min(cfRange.location, 2)
        var lookbackRange = CFRange(location: cfRange.location - lookbackLen, length: lookbackLen)
        if let axRange = AXValueCreate(.cfRange, &lookbackRange) {
            var strRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                axRange,
                &strRef
            ) == .success, let snippet = strRef as? String, let lastChar = snippet.last {
                return .character(lastChar)
            }
        }

        // Fallback path: read kAXValueAttribute using UTF-16 offset semantics.
        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
           let fullString = valueRef as? String {
            let nsString = fullString as NSString
            if cfRange.location <= nsString.length {
                let start = max(0, cfRange.location - lookbackLen)
                let snippet = nsString.substring(with: NSRange(location: start, length: cfRange.location - start))
                if let lastChar = snippet.last {
                    return .character(lastChar)
                }
            }
        }

        return .unavailable
    }
}

/// Primary MVP output sink: rewrites ASR hypotheses directly at the cursor using
/// `HypothesisDiffer`, emitting `kVK_Delete` Backspaces + chunked Unicode `CGEvent`s.
///
/// Safety invariant: verifies the frontmost application PID before emitting any Backspace.
/// If focus moved to another app mid-session, resets the diff anchor instead of deleting
/// unrelated text.
public actor LiveCursorRewriter: DictationOutputSink {
    private static let logger = Logger(subsystem: "com.purr.dictation", category: "LiveCursorRewriter")
    private static let maxUTF16ChunkLength = 16
    private static let deleteKeyCode: CGKeyCode = CGKeyCode(kVK_Delete) // 0x33

    private var differ = HypothesisDiffer()
    private var sessionFocus: FocusContext = .unknown

    public init() {}

    public func beginSession(context: FocusContext) async {
        sessionFocus = context
        differ.resetAnchor()
    }

    public func applyHypothesis(_ text: String, isFinal: Bool, currentFocus: FocusContext) async throws {
        if sessionFocus.appPID > 0 && currentFocus.appPID > 0 && currentFocus.appPID != sessionFocus.appPID {
            Self.logger.warning(
                "Focus changed during dictation (\(self.sessionFocus.bundleIdentifier ?? "?") -> \(currentFocus.bundleIdentifier ?? "?")); resetting rewrite anchor."
            )
            sessionFocus = currentFocus
            differ.resetAnchor()
        }

        let edit = differ.diff(to: text)
        guard !edit.isEmpty else { return }

        try postEdit(edit)
    }

    public func commitUtteranceBoundary() async {
        differ.resetAnchor()
    }

    public func endSession(finalText: String?) async throws {
        differ.resetAnchor()
        sessionFocus = .unknown
    }

    private func postEdit(_ edit: TextEdit) throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw PurrError.outputFailed("Unable to create CGEventSource (check Accessibility permission).")
        }

        if edit.backspaces > 0 {
            for _ in 0..<edit.backspaces {
                guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: Self.deleteKeyCode, keyDown: true),
                      let keyUp = CGEvent(keyboardEventSource: source, virtualKey: Self.deleteKeyCode, keyDown: false) else {
                    throw PurrError.outputFailed("Failed to construct Backspace CGEvent.")
                }
                keyDown.setIntegerValueField(.eventSourceUserData, value: GlobalHotkeyMonitor.syntheticEventMarker)
                keyUp.setIntegerValueField(.eventSourceUserData, value: GlobalHotkeyMonitor.syntheticEventMarker)
                keyDown.post(tap: .cghidEventTap)
                keyUp.post(tap: .cghidEventTap)
                // Brief pacing helps Electron/terminal apps process Backspaces in strict order.
                usleep(1200)
            }
        }

        if !edit.insertText.isEmpty {
            let utf16Units = Array(edit.insertText.utf16)
            var offset = 0
            while offset < utf16Units.count {
                let end = min(offset + Self.maxUTF16ChunkLength, utf16Units.count)
                let chunk = Array(utf16Units[offset..<end])

                guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                    throw PurrError.outputFailed("Failed to construct Unicode CGEvent.")
                }

                keyDown.setIntegerValueField(.eventSourceUserData, value: GlobalHotkeyMonitor.syntheticEventMarker)
                keyUp.setIntegerValueField(.eventSourceUserData, value: GlobalHotkeyMonitor.syntheticEventMarker)

                chunk.withUnsafeBufferPointer { ptr in
                    guard let base = ptr.baseAddress else { return }
                    keyDown.keyboardSetUnicodeString(stringLength: ptr.count, unicodeString: base)
                    keyUp.keyboardSetUnicodeString(stringLength: ptr.count, unicodeString: base)
                }

                keyDown.post(tap: .cghidEventTap)
                keyUp.post(tap: .cghidEventTap)
                offset = end
                usleep(1000)
            }
        }
    }
}
