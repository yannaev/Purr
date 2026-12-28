import Foundation

public enum LanguageMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case autoVoice
    case russian
    case english
    case followKeyboard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoVoice: return "Auto (Voice RU/EN)"
        case .russian: return "Russian"
        case .english: return "English"
        case .followKeyboard: return "Follow Keyboard (RU/EN)"
        }
    }
}

public struct LanguageDetectionResult: Equatable, Sendable {
    public let language: ResolvedLanguage
    public let confidence: Float

    public init(language: ResolvedLanguage, confidence: Float) {
        self.language = language
        self.confidence = confidence
    }
}

public enum ResolvedLanguage: String, Codable, Sendable, Equatable {
    case russian = "ru"
    case english = "en"

    public var badge: String {
        switch self {
        case .russian: return "RU"
        case .english: return "EN"
        }
    }
}

public enum OutputMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case liveRewrite
    case pasteOnStop

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .liveRewrite: return "Live at Cursor"
        case .pasteOnStop: return "Paste on Stop (Fallback)"
        }
    }
}

public struct FocusContext: Equatable, Sendable {
    public let appPID: Int32
    public let bundleIdentifier: String?

    public init(appPID: Int32, bundleIdentifier: String?) {
        self.appPID = appPID
        self.bundleIdentifier = bundleIdentifier
    }

    public static let unknown = FocusContext(appPID: -1, bundleIdentifier: nil)
}

public struct ModelDownloadProgress: Equatable, Sendable {
    public let currentFile: String
    public let fractionCompleted: Double
    public let bytesCompleted: Int64
    public let totalBytes: Int64

    public init(
        currentFile: String,
        fractionCompleted: Double,
        bytesCompleted: Int64,
        totalBytes: Int64
    ) {
        self.currentFile = currentFile
        self.fractionCompleted = fractionCompleted
        self.bytesCompleted = bytesCompleted
        self.totalBytes = totalBytes
    }
}

public enum DictationState: Equatable, Sendable {
    case idle
    case downloadingModels(ModelDownloadProgress)
    case loadingEngine
    case listening(language: ResolvedLanguage, audioLevel: Float, previewText: String)
    case finalizing(language: ResolvedLanguage)
    case error(String)

    public var isActive: Bool {
        switch self {
        case .listening, .finalizing, .loadingEngine:
            return true
        case .idle, .downloadingModels, .error:
            return false
        }
    }
}

public enum PurrError: Error, LocalizedError, Equatable, Sendable {
    case modelsNotDownloaded
    case modelDownloadFailed(String)
    case gzipDecompressionFailed(String)
    case engineLoadFailed(String)
    case sessionCreationFailed(String)
    case audioCaptureFailed(String)
    case missingPermission(String)
    case outputFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelsNotDownloaded:
            return "Speech recognition models are not downloaded yet."
        case .modelDownloadFailed(let detail):
            return "Model download failed: \(detail)"
        case .gzipDecompressionFailed(let detail):
            return "Failed to decompress model archive: \(detail)"
        case .engineLoadFailed(let detail):
            return "Failed to load TinyASR engine: \(detail)"
        case .sessionCreationFailed(let detail):
            return "Failed to create TinyASR session: \(detail)"
        case .audioCaptureFailed(let detail):
            return "Microphone capture failed: \(detail)"
        case .missingPermission(let detail):
            return "Missing macOS permission: \(detail)"
        case .outputFailed(let detail):
            return "Text insertion failed: \(detail)"
        }
    }
}
