import CTinyASR
import Foundation
import OSLog

/// Actor wrapping the `CTinyASR` C API (`tinyasr.h` v10 + `tinylid.h`).
/// All C pointers (`tinyasr_models*`, `tinyasr_session*`, `TinylidModel*`) are confined strictly to this actor.
public actor TinyASREngine: ASREngine {
    private static let logger = Logger(subsystem: "com.purr.dictation", category: "TinyASREngine")

    private struct NativePointer: @unchecked Sendable {
        let raw: OpaquePointer
    }

    private var modelsPointer: NativePointer?
    private var sessionPointer: NativePointer?
    private var lidPointer: NativePointer?

    public init() {}

    deinit {
        if let session = sessionPointer {
            tinyasr_session_free(session.raw)
        }
        if let models = modelsPointer {
            tinyasr_free(models.raw)
        }
        if let lid = lidPointer {
            tinylid_free(lid.raw)
        }
    }

    public var isLoaded: Bool {
        modelsPointer != nil
    }

    public static var libraryAPIVersion: UInt32 {
        tinyasr_version()
    }

    public func load(paths: ModelPaths) async throws {
        unload()

        var errorBuffer = [CChar](repeating: 0, count: 512)
        let loaded = paths.asrModelURL.path.withCString { asrPath in
            paths.vadModelURL.path.withCString { vadPath in
                tinyasr_load_file(asrPath, vadPath, &errorBuffer, errorBuffer.count)
            }
        }

        guard let loaded else {
            let reason = decodeCString(errorBuffer)
            throw PurrError.engineLoadFailed(reason.isEmpty ? "Unknown error loading TinyASR models" : reason)
        }

        let threads = ctinyasr_configure_apple_parallel(loaded)
        modelsPointer = NativePointer(raw: loaded)

        let langCount = tinyasr_lang_count(loaded)
        var supportedLanguages: [String] = []
        for idx in 0..<langCount {
            if let cLang = tinyasr_lang(loaded, idx) {
                supportedLanguages.append(String(cString: cLang))
            }
        }

        Self.logger.info(
            "TinyASR v\(tinyasr_version()) loaded (\(threads) GCD threads, languages: \(supportedLanguages.joined(separator: ", ")))"
        )

        loadLIDIfAvailable(paths: paths)
    }

    public func loadLIDIfAvailable(paths: ModelPaths) {
        guard lidPointer == nil else { return }
        guard FileManager.default.fileExists(atPath: paths.lidModelURL.path) else {
            return
        }

        guard let lidData = try? Data(contentsOf: paths.lidModelURL), !lidData.isEmpty else {
            return
        }

        let loadedLID: OpaquePointer? = lidData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return tinylid_load(base, rawBuf.count)
        }

        guard let loadedLID else {
            Self.logger.warning("Failed to parse tinylid.bin; voice language auto-detect disabled.")
            return
        }

        if let vadData = try? Data(contentsOf: paths.vadModelURL), !vadData.isEmpty {
            _ = vadData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return Int32(-1) }
                return tinylid_set_vad(loadedLID, base, rawBuf.count)
            }
        }

        let threads = ctinyasr_configure_lid_parallel(loadedLID)
        lidPointer = NativePointer(raw: loadedLID)
        Self.logger.info("TinyLID loaded (\(threads) GCD threads, \(tinylid_num_languages(loadedLID)) languages).")
    }

    public func unload() {
        if let session = sessionPointer {
            tinyasr_session_free(session.raw)
            sessionPointer = nil
        }
        if let models = modelsPointer {
            tinyasr_free(models.raw)
            modelsPointer = nil
        }
        if let lid = lidPointer {
            tinylid_free(lid.raw)
            lidPointer = nil
        }
    }

    public func startSession(language: ResolvedLanguage) async throws {
        guard let models = modelsPointer?.raw else {
            throw PurrError.engineLoadFailed("TinyASR models are not loaded.")
        }

        if let existing = sessionPointer {
            tinyasr_session_free(existing.raw)
            sessionPointer = nil
        }

        var errorBuffer = [CChar](repeating: 0, count: 512)
        let created = language.rawValue.withCString { langCString in
            tinyasr_session_new(
                models,
                langCString,
                ctinyasr_monotonic_clock,
                0, // default beam width (4) for second-pass accuracy
                0, // full speed on Apple Silicon
                &errorBuffer,
                errorBuffer.count
            )
        }

        guard let created else {
            let reason = decodeCString(errorBuffer)
            throw PurrError.sessionCreationFailed(
                reason.isEmpty ? "Could not start TinyASR session for '\(language.rawValue)'" : reason
            )
        }

        sessionPointer = NativePointer(raw: created)
    }

    public func pushAudio(_ samples: [Float]) async throws -> [ASRStreamEvent] {
        guard let session = sessionPointer?.raw, !samples.isEmpty else {
            return []
        }

        let rawJSON: String? = samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return nil }
            guard let cStr = tinyasr_session_push(session, base, buffer.count) else {
                return nil
            }
            return String(cString: cStr)
        }

        guard let rawJSON, !rawJSON.isEmpty else {
            return []
        }

        return try TinyASREventParser.parse(jsonString: rawJSON)
    }

    public func finishSession() async throws -> [ASRStreamEvent] {
        guard let session = sessionPointer?.raw else {
            return []
        }
        defer {
            tinyasr_session_free(session)
            sessionPointer = nil
        }

        guard let cStr = tinyasr_session_finish(session) else {
            return []
        }

        let rawJSON = String(cString: cStr)
        guard !rawJSON.isEmpty else { return [] }
        return try TinyASREventParser.parse(jsonString: rawJSON)
    }

    public func cancelSession() async {
        if let session = sessionPointer {
            tinyasr_session_free(session.raw)
            sessionPointer = nil
        }
    }

    public func detectLanguage(samples: [Float], minSpeechSamples: Int) async -> LanguageDetectionResult? {
        guard let lid = lidPointer?.raw, !samples.isEmpty else {
            return nil
        }

        // First verify how much actual speech Silero VAD hears so we don't classify silence.
        var speechBuf = [Float](repeating: 0, count: samples.count)
        let speechCount: Int64 = samples.withUnsafeBufferPointer { inBuf in
            speechBuf.withUnsafeMutableBufferPointer { outBuf in
                guard let inBase = inBuf.baseAddress, let outBase = outBuf.baseAddress else { return -1 }
                return tinylid_speech(lid, inBase, inBuf.count, outBase)
            }
        }

        if speechCount >= 0 && Int(speechCount) < minSpeechSamples {
            return nil
        }

        var langBuf = [CChar](repeating: 0, count: 32)
        var probability: Float = 0

        let status: Int32 = samples.withUnsafeBufferPointer { inBuf in
            guard let base = inBuf.baseAddress else { return -1 }
            return "ru,en".withCString { candidates in
                tinylid_detect(lid, base, inBuf.count, candidates, &langBuf, langBuf.count, &probability)
            }
        }

        guard status == 1 else {
            return nil
        }

        let code = decodeCString(langBuf).lowercased()
        let resolved: ResolvedLanguage = (code == "en") ? .english : .russian
        Self.logger.debug("TinyLID detected '\(code)' (p=\(probability, format: .fixed(precision: 2)), speech=\(speechCount) samples)")
        return LanguageDetectionResult(language: resolved, confidence: probability)
    }

    private func decodeCString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
