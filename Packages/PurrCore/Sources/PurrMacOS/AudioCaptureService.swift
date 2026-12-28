@preconcurrency import AVFoundation
import Foundation
import OSLog
import PurrCore

/// Captures microphone audio via `AVAudioEngine`, resamples to mono 16 kHz Float32 PCM,
/// and streams chunks off the real-time audio render thread.
public final class AudioCaptureService: AudioCaptureProvider, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.purr.dictation", category: "AudioCapture")
    private static let targetSampleRate: Double = 16_000.0

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var continuation: AsyncStream<AudioChunk>.Continuation?

    public init() {}

    deinit {
        stopSynchronously()
    }

    public func startCapture() async throws -> AsyncStream<AudioChunk> {
        stopSynchronously()

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw PurrError.audioCaptureFailed("Failed to construct 16 kHz mono Float32 audio format.")
        }

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw PurrError.audioCaptureFailed("No active audio input device available.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw PurrError.audioCaptureFailed(
                "Unable to create audio converter from \(inputFormat.sampleRate) Hz to 16000 Hz."
            )
        }

        let (stream, streamContinuation) = AsyncStream<AudioChunk>.makeStream(
            bufferingPolicy: .bufferingNewest(64)
        )

        lock.withLock {
            self.engine = audioEngine
            self.continuation = streamContinuation
        }

        let ratio = Self.targetSampleRate / inputFormat.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            let inputFrames = buffer.frameLength
            guard inputFrames > 0 else { return }

            let outputCapacity = AVAudioFrameCount(ceil(Double(inputFrames) * ratio)) + 32
            guard let convertedBuffer = AVAudioPCMBuffer(
                pcmFormat: targetFormat,
                frameCapacity: outputCapacity
            ) else {
                return
            }

            var error: NSError?
            var didSupplyInput = false
            let status = converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                if didSupplyInput {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                didSupplyInput = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, error == nil else { return }
            let frameCount = Int(convertedBuffer.frameLength)
            guard frameCount > 0, let channelData = convertedBuffer.floatChannelData?[0] else {
                return
            }

            var samples = [Float](repeating: 0, count: frameCount)
            var sumSquares: Float = 0
            for i in 0..<frameCount {
                let s = channelData[i]
                samples[i] = s
                sumSquares += s * s
            }

            let rms = sqrt(sumSquares / Float(frameCount))
            // Boost speech RMS gently into [0, 1] for crisp HUD visual feedback.
            let normalizedLevel = min(1.0, rms * 6.0)
            streamContinuation.yield(AudioChunk(samples: samples, rmsLevel: normalizedLevel))
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stopSynchronously()
            throw PurrError.audioCaptureFailed(error.localizedDescription)
        }

        Self.logger.info("Audio capture started (hardware \(inputFormat.sampleRate) Hz -> 16000 Hz).")
        return stream
    }

    public func stopCapture() async {
        stopSynchronously()
    }

    private func stopSynchronously() {
        let (activeEngine, activeContinuation): (AVAudioEngine?, AsyncStream<AudioChunk>.Continuation?) = lock.withLock {
            let e = engine
            let c = continuation
            engine = nil
            continuation = nil
            return (e, c)
        }

        if let activeEngine {
            activeEngine.inputNode.removeTap(onBus: 0)
            activeEngine.stop()
        }
        activeContinuation?.finish()
    }
}
