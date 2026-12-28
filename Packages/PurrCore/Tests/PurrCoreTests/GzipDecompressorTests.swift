import Foundation
import Testing
import zlib
@testable import PurrCore

@Suite("GzipDecompressor")
struct GzipDecompressorTests {
    @Test("Decompresses gzip file and raw gzip data round-trip")
    func roundTripGzip() throws {
        let originalText = "Purr TinyASR model payload — проверка кириллицы 12345!\n"
        let originalData = Data(originalText.utf8)
        let compressed = try gzipCompress(originalData)

        let decodedData = try GzipDecompressor.decompress(data: compressed)
        #expect(decodedData == originalData)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let src = tempDir.appendingPathComponent("sample.gz")
        let dst = tempDir.appendingPathComponent("sample.txt")
        try compressed.write(to: src)

        try GzipDecompressor.decompress(sourceURL: src, destinationURL: dst)
        let decodedFile = try Data(contentsOf: dst)
        #expect(decodedFile == originalData)
    }

    @Test("Throws gzipDecompressionFailed on corrupted input")
    func invalidGzipThrows() {
        let garbage = Data([0x01, 0x02, 0x03, 0x04])
        #expect(throws: PurrError.self) {
            _ = try GzipDecompressor.decompress(data: garbage)
        }
    }

    private func gzipCompress(_ input: Data) throws -> Data {
        var stream = z_stream()
        let status = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            16 + MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        #expect(status == Z_OK)
        defer { deflateEnd(&stream) }

        var output = Data()
        var outBuf = [UInt8](repeating: 0, count: 4096)

        input.withUnsafeBytes { raw in
            stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = uInt(input.count)

            var defStatus: Int32 = Z_OK
            repeat {
                let produced: Int = outBuf.withUnsafeMutableBufferPointer { ptr in
                    stream.next_out = ptr.baseAddress
                    stream.avail_out = uInt(ptr.count)
                    defStatus = deflate(&stream, Z_FINISH)
                    return ptr.count - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: outBuf[0..<produced])
                }
            } while defStatus == Z_OK
        }

        return output
    }
}
