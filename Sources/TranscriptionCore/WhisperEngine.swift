import Foundation
import whisper

public final class LabCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.lock(); value = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

public struct TranscriptSegment: Identifiable, Sendable {
    public let id: Int
    public let start: Double
    public let end: Double
    public let text: String
}
public struct LabTranscript: Sendable {
    public let segments: [TranscriptSegment]
    public let detectedLanguage: String
    public let audioSeconds: Double
    public let elapsedSeconds: Double
    public let reusedModel: Bool
    public var text: String { segments.map(\.text).joined(separator: "\n") }
}
public enum LabProgress: Sendable {
    case validatingModel, loadingModel, decoding(Double), transcribing(Int)
}
private final class JobCallbacks {
    let cancellation: LabCancellation
    let progress: @Sendable (LabProgress) -> Void
    init(_ cancellation: LabCancellation, _ progress: @escaping @Sendable (LabProgress) -> Void) {
        self.cancellation = cancellation; self.progress = progress
    }
}

public actor WhisperEngine {
    public static let shared = WhisperEngine()
    private var processing = false
    private var context: OpaquePointer?
    private var loadedURL: URL?
    public init() {}
    deinit { if let context { whisper_free(context) } }
    public var isResident: Bool { context != nil }
    public func unload() {
        if let context { whisper_free(context) }
        context = nil; loadedURL = nil
    }
    public func transcribe(audio: URL, model: URL, language: String = "en", cancellation: LabCancellation,
                           progress: @escaping @Sendable (LabProgress) -> Void = { _ in }) async throws -> LabTranscript {
        guard !processing else { throw LabError("The lab already has an active analysis.") }
        processing = true
        defer { processing = false }
        guard language == "en" || language == "auto" || language == "pt" else { throw LabError("Unsupported language selection.") }
        if cancellation.isCancelled { throw CancellationError() }
        let sourceBefore = try FileManager.default.attributesOfItem(atPath: audio.path)
        let start = Date()
        let samples = try await AudioDecoder.samples(from: audio, cancelled: { cancellation.isCancelled }) { progress(.decoding($0)) }
        if cancellation.isCancelled { throw CancellationError() }
        let reused = context != nil && loadedURL == model
        if !reused {
            progress(.validatingModel)
            try ModelIntegrity.verify(model, bytes: BaseModel.bytes, sha256: BaseModel.sha256, cancelled: { cancellation.isCancelled })
            unload()
            progress(.loadingModel)
            var options = whisper_context_default_params()
            options.use_gpu = false // Explicit CPU baseline; qualify each Mac architecture separately.
            context = model.path.withCString { whisper_init_from_file_with_params($0, options) }
            guard context != nil else { throw LabError("Whisper Base could not be loaded. Release the model and retry.") }
            loadedURL = model
        }
        if cancellation.isCancelled { throw CancellationError() }
        guard let context else { throw LabError("Whisper model is unavailable.") }
        let callbacks = JobCallbacks(cancellation, progress)
        let pointer = Unmanaged.passUnretained(callbacks).toOpaque()
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount)))
        params.no_context = true
        params.translate = false
        params.print_progress = false; params.print_realtime = false
        params.print_timestamps = false; params.print_special = false
        params.progress_callback_user_data = pointer
        params.progress_callback = { _, _, percent, data in
            guard let data else { return }
            Unmanaged<JobCallbacks>.fromOpaque(data).takeUnretainedValue().progress(.transcribing(Int(percent)))
        }
        params.abort_callback_user_data = pointer
        params.abort_callback = { data in
            guard let data else { return true }
            return Unmanaged<JobCallbacks>.fromOpaque(data).takeUnretainedValue().cancellation.isCancelled
        }
        params.encoder_begin_callback_user_data = pointer
        params.encoder_begin_callback = { _, _, data in
            guard let data else { return false }
            return !Unmanaged<JobCallbacks>.fromOpaque(data).takeUnretainedValue().cancellation.isCancelled
        }
        progress(.transcribing(0))
        let result = language.withCString { lang -> Int32 in
            params.language = lang
            return samples.withUnsafeBufferPointer { buffer in
                withExtendedLifetime(callbacks) { whisper_full(context, params, buffer.baseAddress, Int32(buffer.count)) }
            }
        }
        if cancellation.isCancelled { unload(); throw CancellationError() }
        guard result == 0 else { unload(); throw LabError("Whisper could not finish this recording (code \(result)).") }
        let sourceAfter = try FileManager.default.attributesOfItem(atPath: audio.path)
        guard sourceBefore[.size] as? NSNumber == sourceAfter[.size] as? NSNumber,
              sourceBefore[.modificationDate] as? Date == sourceAfter[.modificationDate] as? Date,
              sourceBefore[.systemFileNumber] as? NSNumber == sourceAfter[.systemFileNumber] as? NSNumber else {
            throw LabError("The source audio changed during analysis. Refresh and analyze again.")
        }
        let count = whisper_full_n_segments(context)
        var segments: [TranscriptSegment] = []
        for index in 0..<count {
            let text = String(cString: whisper_full_get_segment_text(context, index)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            segments.append(TranscriptSegment(id: Int(index), start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                end: Double(whisper_full_get_segment_t1(context, index)) / 100, text: text))
        }
        let languageID = whisper_full_lang_id(context)
        let detected = whisper_lang_str(languageID).map { String(cString: $0) } ?? "unknown"
        return LabTranscript(segments: segments, detectedLanguage: detected,
            audioSeconds: Double(samples.count) / AudioDecoder.sampleRate,
            elapsedSeconds: Date().timeIntervalSince(start), reusedModel: reused)
    }
}
