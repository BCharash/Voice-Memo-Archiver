import AVFoundation
import CryptoKit
import XCTest
@testable import TranscriptionCore

final class TranscriptionCoreTests: XCTestCase {
    func testModelIntegrityRejectsTruncatedAndWrongContent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("model.bin")
        let bytes = Data("verified fixture".utf8)
        try bytes.write(to: url)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        XCTAssertNoThrow(try ModelIntegrity.verify(url, bytes: Int64(bytes.count), sha256: digest))
        XCTAssertThrowsError(try ModelIntegrity.verify(url, bytes: Int64(bytes.count + 1), sha256: digest))
        XCTAssertThrowsError(try ModelIntegrity.verify(url, bytes: Int64(bytes.count), sha256: String(repeating: "0", count: 64)))
        XCTAssertThrowsError(try ModelIntegrity.verify(url, bytes: Int64(bytes.count), sha256: digest, cancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
    func testDecoderConvertsStereoTo16kMonoAndHonorsCancellation() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
            buffer.frameLength = 48_000
            for channel in 0..<2 {
                for frame in 0..<48_000 { buffer.floatChannelData![channel][frame] = 0.2 * sin(Float(frame) * 2 * .pi * 440 / 48_000) }
            }
            try file.write(from: buffer)
        }
        let samples = try await AudioDecoder.samples(from: url, cancelled: { false })
        XCTAssertEqual(samples.count, 16_000, accuracy: 4)
        XCTAssertTrue(samples.allSatisfy(\.isFinite))
        XCTAssertGreaterThan(samples.map { abs($0) }.max() ?? 0, 0.1)
        do { _ = try await AudioDecoder.samples(from: url, cancelled: { true }); XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
    func testDecoderTimeRangeStopsBeforeTheRestOfRecording() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 31 * 16_000)!
            buffer.frameLength = 31 * 16_000
            for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][frame] = frame < 30 * 16_000 ? 0.2 : 0.8 }
            try file.write(from: buffer)
        }
        let before = try Data(contentsOf: url)
        let samples = try await AudioDecoder.samples(from: url, limitSeconds: 30, cancelled: { false })
        XCTAssertEqual(samples.count, 30 * 16_000, accuracy: 4)
        XCTAssertLessThan(samples.max() ?? 1, 0.3)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
    func testModelStateDoesNotCreateFoldersOrClaimDownload() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModelStore(directory: directory)
        let available = await store.isAvailable()
        XCTAssertFalse(available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testDecoderReadsAACM4AWithoutChangingSource() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
            ])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100)!
            buffer.frameLength = 44_100
            for frame in 0..<44_100 {
                buffer.floatChannelData![0][frame] = 0.2 * sin(Float(frame) * 2 * .pi * 440 / 44_100)
            }
            try file.write(from: buffer)
        }
        let before = try Data(contentsOf: url)
        let samples = try await AudioDecoder.samples(from: url, cancelled: { false })
        XCTAssertEqual(samples.count, 16_000, accuracy: 800)
        XCTAssertGreaterThan(samples.map { abs($0) }.max() ?? 0, 0.1)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
    func testCancellationIsVisibleAcrossThreads() {
        let flag = LabCancellation()
        XCTAssertFalse(flag.isCancelled)
        DispatchQueue.global().sync { flag.cancel() }
        XCTAssertTrue(flag.isCancelled)
    }
    func testOneLongTranscriptionProvidesTimedThirtySecondInput() async throws {
        guard let model = ProcessInfo.processInfo.environment["VOICE_MEMO_TEST_MODEL"],
              let audio = ProcessInfo.processInfo.environment["VOICE_MEMO_TEST_AUDIO"] else { throw XCTSkip("Requires public Whisper fixtures.") }
        let samples = try await AudioDecoder.samples(from: URL(fileURLWithPath: audio), cancelled: { false })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count * 4))!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = samples[i % samples.count] }
            try file.write(from: buffer)
        }
        let engine = WhisperEngine()
        let transcript = try await engine.transcribe(audio: url, model: URL(fileURLWithPath: model), cancellation: LabCancellation())
        XCTAssertGreaterThan(transcript.audioSeconds, 30)
        XCTAssertTrue(transcript.tokens.contains { $0.end > 30 })
        let inputs = TranscriptInputs.sources(text: transcript.text, tokens: transcript.tokens, audioSeconds: transcript.audioSeconds)
        XCTAssertEqual(inputs.count, 4)
        XCTAssertEqual(inputs[.full], transcript.text)
        XCTAssertGreaterThan(inputs[.thirtySeconds]!.count, 30)
        XCTAssertLessThan(inputs[.thirtySeconds]!.count, transcript.text.count)
        print("Single-transcription inputs: full \(transcript.text.count) chars; first 30 s \(inputs[.thirtySeconds]!.count) chars; audio \(transcript.audioSeconds)s")
        await engine.unload()
    }
    func testWhisperBasePublicFixtureAndResidentReuse() async throws {
        guard let modelPath = ProcessInfo.processInfo.environment["VOICE_MEMO_TEST_MODEL"],
              let audioPath = ProcessInfo.processInfo.environment["VOICE_MEMO_TEST_AUDIO"] else {
            throw XCTSkip("Set explicit model/audio fixture paths for the offline inference qualification.")
        }
        let engine = WhisperEngine()
        let first = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), cancellation: LabCancellation())
        XCTAssertFalse(first.reusedModel)
        XCTAssertTrue(first.text.lowercased().contains("country"), first.text)
        let second = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), cancellation: LabCancellation())
        XCTAssertTrue(second.reusedModel)
        XCTAssertFalse(first.tokens.isEmpty)
        XCTAssertTrue(first.tokens.contains { $0.end > 0 })
        let allThreads = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), cpuThreads: ProcessInfo.processInfo.activeProcessorCount, cancellation: LabCancellation())
        XCTAssertTrue(allThreads.reusedModel)
        XCTAssertEqual(allThreads.cpuThreads, ProcessInfo.processInfo.activeProcessorCount)
        XCTAssertTrue(allThreads.text.lowercased().contains("country"))
        print("Whisper thread comparison: 4 threads \(second.transcriptionSeconds)s; all \(allThreads.cpuThreads) threads \(allThreads.transcriptionSeconds)s")
        XCTAssertTrue(second.text.lowercased().contains("country"), second.text)
        XCTAssertEqual(first.requestedBackend, .cpu)
        XCTAssertEqual(first.backendStatus, "CPU")
        XCTAssertGreaterThan(first.modelLoadSeconds, 0)
        XCTAssertEqual(second.modelLoadSeconds, 0)
        XCTAssertGreaterThan(second.transcriptionSeconds, 0)
        let metal = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), backend: .metal, cancellation: LabCancellation())
        XCTAssertFalse(metal.reusedModel, "Changing backend must reload the context")
        XCTAssertEqual(metal.requestedBackend, .metal)
        if !LabBackend.supportsMetal {
            XCTAssertEqual(metal.backendStatus, "CPU fallback (Metal requires Apple Silicon in this build)")
        }
        XCTAssertTrue(metal.text.lowercased().contains("country"), metal.text)
        let metalWarm = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), backend: .metal, cancellation: LabCancellation())
        XCTAssertTrue(metalWarm.reusedModel)
        XCTAssertTrue(metalWarm.text.lowercased().contains("country"), metalWarm.text)
        XCTAssertFalse(metalWarm.backendStatus.contains("unconfirmed"))
        XCTAssertEqual(metalWarm.modelLoadSeconds, 0)
        let cpuAgain = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), cancellation: LabCancellation())
        XCTAssertFalse(cpuAgain.reusedModel)
        XCTAssertEqual(cpuAgain.backendStatus, "CPU")
        print("BACKEND COMPARISON: CPU warm transcribe \(second.transcriptionSeconds)s; Metal warm transcribe \(metalWarm.transcriptionSeconds)s; \(metal.backendStatus)")
        let opening = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), scope: .opening, cancellation: LabCancellation())
        XCTAssertEqual(opening.scope, .opening)
        XCTAssertTrue(opening.reusedModel)
        XCTAssertLessThanOrEqual(opening.audioSeconds, 30)
        XCTAssertTrue(opening.text.lowercased().contains("country"))
        let flag = LabCancellation(); flag.cancel()
        do {
            _ = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), cancellation: flag)
            XCTFail("Cancelled inference should not run")
        } catch { XCTAssertTrue(error is CancellationError) }
        let duringInference = LabCancellation()
        do {
            _ = try await engine.transcribe(audio: URL(fileURLWithPath: audioPath), model: URL(fileURLWithPath: modelPath), cancellation: duringInference) { event in
                if case .transcribing = event { duringInference.cancel() }
            }
            XCTFail("Cancellation entering inference should abort")
        } catch { XCTAssertTrue(error is CancellationError) }
        let residentAfterCancellation = await engine.isResident
        XCTAssertFalse(residentAfterCancellation)
        await engine.unload()
        let resident = await engine.isResident
        XCTAssertFalse(resident)
        print("Whisper public fixture: first \(first.elapsedSeconds)s; reused \(second.elapsedSeconds)s; \(first.audioSeconds)s audio; CPU; no private recordings used.")
    }
}
