import Carbon
import Foundation
import PurrCore

@MainActor
public final class MacOSLanguageResolver: LanguageResolving {
    public init() {}

    public func resolveLanguage(for mode: LanguageMode) -> ResolvedLanguage {
        switch mode {
        case .autoVoice, .russian:
            return .russian
        case .english:
            return .english
        case .followKeyboard:
            return Self.currentKeyboardLanguage()
        }
    }

    public static func currentKeyboardLanguage() -> ResolvedLanguage {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return .english
        }

        if let rawLanguages = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) {
            let languages = Unmanaged<CFArray>.fromOpaque(rawLanguages).takeUnretainedValue() as? [String] ?? []
            if languages.contains(where: { $0.lowercased().hasPrefix("ru") }) {
                return .russian
            }
            if languages.contains(where: { $0.lowercased().hasPrefix("en") }) {
                return .english
            }
        }

        if let rawID = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) {
            let id = (Unmanaged<CFString>.fromOpaque(rawID).takeUnretainedValue() as String).lowercased()
            if id.contains("russian") || id.contains("cyrillic") {
                return .russian
            }
        }

        return .english
    }
}
