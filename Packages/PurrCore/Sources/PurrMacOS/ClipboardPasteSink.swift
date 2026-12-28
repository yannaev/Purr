import AppKit
import Carbon
import CoreGraphics
import Foundation
import PurrCore

/// Fallback output sink: buffers live preview for the floating HUD and pastes the final
/// transcript via `NSPasteboard` + `⌘V` on stop, then restores the previous clipboard contents.
public actor ClipboardPasteSink: DictationOutputSink {
    private static let vKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_V) // 0x09

    public init() {}

    public func beginSession(context: FocusContext) async {}

    public func applyHypothesis(_ text: String, isFinal: Bool, currentFocus: FocusContext) async throws {
        // Preview is rendered by the floating HUD via DictationCoordinator state.
    }

    public func commitUtteranceBoundary() async {}

    public func endSession(finalText: String?) async throws {
        guard let text = finalText, !text.isEmpty else { return }
        try await pasteWithClipboardRestore(text)
    }

    @MainActor
    private func pasteWithClipboardRestore(_ text: String) async throws {
        let pasteboard = NSPasteboard.general
        let savedItems = snapshotPasteboard(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard let source = CGEventSource(stateID: .hidSystemState),
              let cmdVDown = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: true),
              let cmdVUp = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: false) else {
            restorePasteboard(pasteboard, items: savedItems)
            throw PurrError.outputFailed("Failed to create Command+V CGEvent.")
        }

        cmdVDown.flags = .maskCommand
        cmdVUp.flags = .maskCommand
        cmdVDown.post(tap: .cghidEventTap)
        cmdVUp.post(tap: .cghidEventTap)

        // Allow target app time to read pasteboard before restoring original contents.
        try? await Task.sleep(for: .milliseconds(180))
        restorePasteboard(pasteboard, items: savedItems)
    }

    @MainActor
    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }
    }

    @MainActor
    private func restorePasteboard(
        _ pasteboard: NSPasteboard,
        items: [[(NSPasteboard.PasteboardType, Data)]]
    ) {
        guard !items.isEmpty else { return }
        pasteboard.clearContents()
        let restored: [NSPasteboardItem] = items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}
