import Foundation

public struct ModelAssetDescriptor: Equatable, Sendable {
    public let localFilename: String
    public let remoteURL: URL
    public let isGzipped: Bool

    public init(localFilename: String, remoteURL: URL, isGzipped: Bool = true) {
        self.localFilename = localFilename
        self.remoteURL = remoteURL
        self.isGzipped = isGzipped
    }
}

public struct ModelPaths: Equatable, Sendable {
    public let asrModelURL: URL
    public let vadModelURL: URL
    public let lidModelURL: URL

    public init(asrModelURL: URL, vadModelURL: URL, lidModelURL: URL? = nil) {
        self.asrModelURL = asrModelURL
        self.vadModelURL = vadModelURL
        self.lidModelURL = lidModelURL
            ?? asrModelURL.deletingLastPathComponent().appendingPathComponent("tinylid.bin")
    }
}

/// Manages downloading, decompressing, and locating TinyASR model files inside
/// `~/Library/Application Support/Purr/models/`.
public actor ModelManager {
    public static let defaultASRModel = ModelAssetDescriptor(
        localFilename: "en-ru-uk.tzf",
        remoteURL: URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/en-ru-uk.tzf.gz")!
    )

    public static let defaultVADModel = ModelAssetDescriptor(
        localFilename: "silero_vad.onnx",
        remoteURL: URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/silero_vad.onnx.gz")!
    )

    public static let defaultLIDModel = ModelAssetDescriptor(
        localFilename: "tinylid.bin",
        remoteURL: URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/tinylid.bin.gz")!
    )

    public nonisolated let modelsDirectory: URL
    public let asrAsset: ModelAssetDescriptor
    public let vadAsset: ModelAssetDescriptor
    public let lidAsset: ModelAssetDescriptor

    public init(
        modelsDirectory: URL? = nil,
        asrAsset: ModelAssetDescriptor = ModelManager.defaultASRModel,
        vadAsset: ModelAssetDescriptor = ModelManager.defaultVADModel,
        lidAsset: ModelAssetDescriptor = ModelManager.defaultLIDModel
    ) {
        if let modelsDirectory {
            self.modelsDirectory = modelsDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.modelsDirectory = appSupport
                .appendingPathComponent("Purr", isDirectory: true)
                .appendingPathComponent("models", isDirectory: true)
        }
        self.asrAsset = asrAsset
        self.vadAsset = vadAsset
        self.lidAsset = lidAsset
    }

    public func modelPaths() -> ModelPaths {
        ModelPaths(
            asrModelURL: modelsDirectory.appendingPathComponent(asrAsset.localFilename),
            vadModelURL: modelsDirectory.appendingPathComponent(vadAsset.localFilename),
            lidModelURL: modelsDirectory.appendingPathComponent(lidAsset.localFilename)
        )
    }

    public func areModelsReady() -> Bool {
        let paths = modelPaths()
        let fm = FileManager.default
        return isValidFile(at: paths.asrModelURL, fileManager: fm)
            && isValidFile(at: paths.vadModelURL, fileManager: fm)
    }

    public func isLIDModelReady() -> Bool {
        let paths = modelPaths()
        return isValidFile(at: paths.lidModelURL, fileManager: FileManager.default)
    }

    public func ensureModelsDownloaded(
        onProgress: @Sendable (ModelDownloadProgress) -> Void = { _ in }
    ) async throws -> ModelPaths {
        let fm = FileManager.default
        try fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        let assets = [vadAsset, lidAsset, asrAsset]
        for (index, asset) in assets.enumerated() {
            let targetURL = modelsDirectory.appendingPathComponent(asset.localFilename)
            if isValidFile(at: targetURL, fileManager: fm) {
                continue
            }
            try await downloadAndInstall(
                asset: asset,
                destinationURL: targetURL,
                assetIndex: index,
                totalAssets: assets.count,
                onProgress: onProgress
            )
        }

        return modelPaths()
    }

    public func ensureLIDModelDownloaded() async throws -> ModelPaths {
        let fm = FileManager.default
        try fm.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        let targetURL = modelsDirectory.appendingPathComponent(lidAsset.localFilename)
        if !isValidFile(at: targetURL, fileManager: fm) {
            try await downloadAndInstall(
                asset: lidAsset,
                destinationURL: targetURL,
                assetIndex: 0,
                totalAssets: 1,
                onProgress: { _ in }
            )
        }
        return modelPaths()
    }

    private func isValidFile(at url: URL, fileManager: FileManager) -> Bool {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return false
        }
        return size.int64Value > 1024
    }

    private func downloadAndInstall(
        asset: ModelAssetDescriptor,
        destinationURL: URL,
        assetIndex: Int,
        totalAssets: Int,
        onProgress: @Sendable (ModelDownloadProgress) -> Void
    ) async throws {
        let fm = FileManager.default
        let tempDownloadURL = modelsDirectory.appendingPathComponent(".\(asset.localFilename).download")
        let tempOutputURL = modelsDirectory.appendingPathComponent(".\(asset.localFilename).tmp")
        defer {
            try? fm.removeItem(at: tempDownloadURL)
            try? fm.removeItem(at: tempOutputURL)
        }

        let (asyncBytes, response) = try await URLSession.shared.bytes(from: asset.remoteURL)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw PurrError.modelDownloadFailed("HTTP \(code) while fetching \(asset.remoteURL.lastPathComponent)")
        }

        let expectedLength = http.expectedContentLength
        if fm.fileExists(atPath: tempDownloadURL.path) {
            try fm.removeItem(at: tempDownloadURL)
        }
        guard fm.createFile(atPath: tempDownloadURL.path, contents: nil) else {
            throw PurrError.modelDownloadFailed("Could not create temporary file for \(asset.localFilename)")
        }
        let handle = try FileHandle(forWritingTo: tempDownloadURL)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        var received: Int64 = 0
        var lastReported: Int64 = 0

        for try await byte in asyncBytes {
            buffer.append(byte)
            if buffer.count >= 64 * 1024 {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)

                if received - lastReported >= 256 * 1024 {
                    lastReported = received
                    reportProgress(
                        filename: asset.localFilename,
                        received: received,
                        expected: expectedLength,
                        assetIndex: assetIndex,
                        totalAssets: totalAssets,
                        onProgress: onProgress
                    )
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            received += Int64(buffer.count)
        }
        try handle.close()

        reportProgress(
            filename: asset.localFilename,
            received: received,
            expected: max(expectedLength, received),
            assetIndex: assetIndex,
            totalAssets: totalAssets,
            onProgress: onProgress
        )

        if asset.isGzipped {
            try GzipDecompressor.decompress(sourceURL: tempDownloadURL, destinationURL: tempOutputURL)
        } else {
            try fm.moveItem(at: tempDownloadURL, to: tempOutputURL)
        }

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempOutputURL, to: destinationURL)
    }

    private func reportProgress(
        filename: String,
        received: Int64,
        expected: Int64,
        assetIndex: Int,
        totalAssets: Int,
        onProgress: @Sendable (ModelDownloadProgress) -> Void
    ) {
        let singleFraction: Double
        if expected > 0 {
            singleFraction = min(1.0, Double(received) / Double(expected))
        } else {
            singleFraction = 0.0
        }
        let overall = (Double(assetIndex) + singleFraction) / Double(max(1, totalAssets))
        onProgress(
            ModelDownloadProgress(
                currentFile: filename,
                fractionCompleted: overall,
                bytesCompleted: received,
                totalBytes: expected
            )
        )
    }
}
