import Foundation
import zlib

/// Streams or decompresses `.gz` (gzip) files using system `zlib`.
public enum GzipDecompressor {
    private static let chunkSize = 64 * 1024

    public static func decompress(sourceURL: URL, destinationURL: URL) throws {
        guard let input = InputStream(url: sourceURL) else {
            throw PurrError.gzipDecompressionFailed("Unable to open input file \(sourceURL.lastPathComponent)")
        }
        input.open()
        defer { input.close() }

        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        guard fileManager.createFile(atPath: destinationURL.path, contents: nil) else {
            throw PurrError.gzipDecompressionFailed("Unable to create output file \(destinationURL.lastPathComponent)")
        }
        let outputHandle = try FileHandle(forWritingTo: destinationURL)
        defer { try? outputHandle.close() }

        var stream = z_stream()
        // 16 + MAX_WBITS tells zlib to decode gzip headers.
        let initStatus = inflateInit2_(
            &stream,
            16 + MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw PurrError.gzipDecompressionFailed("inflateInit2 failed with status \(initStatus)")
        }
        defer { inflateEnd(&stream) }

        var inBuffer = [UInt8](repeating: 0, count: chunkSize)
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var finished = false

        while !finished {
            let bytesRead = input.read(&inBuffer, maxLength: chunkSize)
            if bytesRead < 0 {
                throw PurrError.gzipDecompressionFailed(input.streamError?.localizedDescription ?? "Stream read error")
            }
            if bytesRead == 0 {
                break
            }

            try inBuffer.withUnsafeMutableBufferPointer { inPtr in
                stream.next_in = inPtr.baseAddress
                stream.avail_in = uInt(bytesRead)

                while stream.avail_in > 0 {
                    var status: Int32 = Z_OK
                    let produced: Int = outBuffer.withUnsafeMutableBufferPointer { outPtr in
                        stream.next_out = outPtr.baseAddress
                        stream.avail_out = uInt(chunkSize)
                        status = inflate(&stream, Z_NO_FLUSH)
                        return chunkSize - Int(stream.avail_out)
                    }

                    if produced > 0 {
                        try outputHandle.write(contentsOf: Data(bytes: outBuffer, count: produced))
                    }

                    if status == Z_STREAM_END {
                        finished = true
                        break
                    } else if status != Z_OK && status != Z_BUF_ERROR {
                        throw PurrError.gzipDecompressionFailed("zlib inflate error \(status)")
                    }
                }
            }
        }

        if !finished {
            throw PurrError.gzipDecompressionFailed("Unexpected end of gzip stream for \(sourceURL.lastPathComponent)")
        }
    }

    public static func decompress(data: Data) throws -> Data {
        guard !data.isEmpty else {
            throw PurrError.gzipDecompressionFailed("Empty gzip input")
        }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            16 + MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw PurrError.gzipDecompressionFailed("inflateInit2 failed with status \(initStatus)")
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var status: Int32 = Z_OK

        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                throw PurrError.gzipDecompressionFailed("Invalid data pointer")
            }
            stream.next_in = UnsafeMutablePointer(mutating: baseAddress)
            stream.avail_in = uInt(data.count)

            repeat {
                let produced: Int = outBuffer.withUnsafeMutableBufferPointer { outPtr in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }

                if produced > 0 {
                    output.append(contentsOf: outBuffer[0..<produced])
                }

                if status != Z_OK && status != Z_STREAM_END {
                    throw PurrError.gzipDecompressionFailed("zlib inflate error \(status)")
                }
            } while status != Z_STREAM_END
        }

        return output
    }
}
