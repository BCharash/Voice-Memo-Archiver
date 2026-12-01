import AVFoundation
import CoreMedia
import Foundation

public enum AudioDecoder {
    public static let sampleRate = 16_000.0
    public static let maximumSeconds = 30.0 * 60
    /// AVAssetReader supplies consecutive, resampled PCM buffers without a mutable
    /// converter input callback. Only this recording's mono samples are retained.
    public static func samples(from url: URL, limitSeconds: Double? = nil, startSeconds: Double = 0, cancelled: @escaping () -> Bool,
                               progress: (Double) -> Void = { _ in }) async throws -> [Float] {
        if cancelled() { throw CancellationError() }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration).seconds
        guard tracks.count == 1, let track = tracks.first else {
            throw LabError("This lab checkpoint requires one readable audio track.")
        }
        guard duration.isFinite, duration > 0, startSeconds.isFinite, startSeconds >= 0, startSeconds < duration, (limitSeconds != nil || duration <= maximumSeconds) else {
            throw LabError("This first lab checkpoint supports recordings up to 30 minutes. Choose a shorter recording; audio is never silently truncated.")
        }
        if let limitSeconds, !limitSeconds.isFinite || limitSeconds <= 0 { throw LabError("Invalid audio analysis limit.") }
        let targetSeconds = min(duration - startSeconds, limitSeconds ?? duration)
        guard targetSeconds <= maximumSeconds else { throw LabError("Decode windows must be at most 30 minutes.") }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: startSeconds, preferredTimescale: 16_000), duration: CMTime(seconds: targetSeconds, preferredTimescale: 16_000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw LabError("Cannot decode this audio format for the lab.") }
        reader.add(output)
        guard reader.startReading() else { throw LabError("Could not start reading local audio: \(reader.error?.localizedDescription ?? "unknown decoder error")") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var samples: [Float] = []
        samples.reserveCapacity(Int(targetSeconds * sampleRate) + 4096)
        var lastPercent = -1
        while let buffer = output.copyNextSampleBuffer() {
            if cancelled() { throw CancellationError() }
            guard let description = CMSampleBufferGetFormatDescription(buffer),
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(description),
                  format.pointee.mSampleRate == sampleRate, format.pointee.mChannelsPerFrame == 1,
                  format.pointee.mBitsPerChannel == 32,
                  format.pointee.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  let data = CMSampleBufferGetDataBuffer(buffer) else {
                throw LabError("Decoder did not return 16 kHz mono float audio.")
            }
            let count = CMBlockBufferGetDataLength(data)
            if count == 0 { continue }
            guard count % MemoryLayout<Float>.size == 0 else { throw LabError("Invalid decoded audio buffer.") }
            var chunk = [Float](repeating: 0, count: count / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw LabError("Cannot read decoded audio samples.") }
            samples.append(contentsOf: chunk)
            guard samples.count <= Int(maximumSeconds * sampleRate) + 4096 else {
                throw LabError("Decoded audio exceeds the lab limit.")
            }
            let fraction = min(1, Double(samples.count) / (targetSeconds * sampleRate))
            let percent = Int(fraction * 100)
            if percent != lastPercent { lastPercent = percent; progress(fraction) }
        }
        if cancelled() { throw CancellationError() }
        guard reader.status == .completed else { throw LabError("Audio decoding did not finish. The source has not been changed.") }
        guard !samples.isEmpty, samples.allSatisfy(\.isFinite) else { throw LabError("Audio samples are empty or invalid.") }
        return samples
    }
}
