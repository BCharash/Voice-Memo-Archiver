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
public enum LabBackend: String, CaseIterable, Identifiable, Sendable {
    case cpu = "CPU", metal = "Metal"
    public var id: String { rawValue }
    public static var supportsMetal: Bool {
        // The pinned framework failed transcript/crash qualification on Intel.
        // Never enter that native path there; Apple Silicon remains a lab option.
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }
}

// whisper.cpp has a process-wide logger. Retain only backend initialization
// evidence, never recording paths or text. Production uses one shared engine.
private final class BackendEvidence: @unchecked Sendable {
    static let shared = BackendEvidence()
    private let lock = NSLock()
    private var lines = ""
    func reset() { lock.lock(); lines = ""; lock.unlock() }
    func accept(_ line: String) {
        guard line.hasPrefix("whisper_backend_init_gpu:") else { return }
        lock.lock(); lines += String(line.prefix(512)); lock.unlock()
    }
    func status(for backend: LabBackend) -> String {
        guard backend == .metal else { return "CPU" }
        lock.lock(); let evidence = lines; lock.unlock()
        if evidence.contains("no GPU found") || evidence.contains("failed to initialize") {
            return "CPU fallback (Metal unavailable)"
        }
        if evidence.contains("using Metal backend") { return "Metal + CPU" }
        return "Metal requested; backend unconfirmed"
    }
}

public struct LabTranscript: Sendable {
    public let variant: WhisperModelChoice
    public let scope: LabScope
    public let sourceIdentity: AudioSourceIdentity
    public let tokens: [TimedToken]
    public let cpuThreads: Int
    public let segments: [TranscriptSegment]
    public let detectedLanguage: String
    public let audioSeconds: Double
    public let elapsedSeconds: Double
    public let reusedModel: Bool
    public let requestedBackend: LabBackend
    public let backendStatus: String
    public let preparationSeconds: Double
    public let modelLoadSeconds: Double
    public let transcriptionSeconds: Double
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
    private var loadedVariant: WhisperModelChoice?
    private var loadedBackend: LabBackend?
    private var backendStatus = "CPU"
    public init() {}
    deinit { if let context { whisper_free(context) } }
    public var isResident: Bool { context != nil }
    public func unload() {
        if let context { whisper_free(context) }
        context = nil; loadedURL = nil; loadedVariant = nil; loadedBackend = nil
    }
    public func transcribe(audio: URL, model: URL, variant: WhisperModelChoice = .base, language: String = "en", backend: LabBackend = .cpu, scope: LabScope = .full, cpuThreads: Int = 4, windowStart: Double = 0, windowDuration: Double? = nil, cancellation: LabCancellation,
                           progress: @escaping @Sendable (LabProgress) -> Void = { _ in }) async throws -> LabTranscript {
        guard !processing else { throw LabError("The lab already has an active analysis.") }
        processing = true
        defer { processing = false }
        guard language == "en" || language == "auto" || language == "pt" else { throw LabError("Unsupported language selection.") }
        if cancellation.isCancelled { throw CancellationError() }
        let sourceBefore = try AudioSourceIdentity.capture(audio)
        let start = ProcessInfo.processInfo.systemUptime
        let decoded = try await AudioDecoder.samples(from: audio, limitSeconds: windowDuration ?? (scope == .opening ? 30 : nil), startSeconds: windowStart, cancelled: { cancellation.isCancelled }) { progress(.decoding($0)) }
        if cancellation.isCancelled { throw CancellationError() }
        let sampleCount = scope.sampleCount(available: decoded.count, rate: AudioDecoder.sampleRate)
        let samples = sampleCount == decoded.count ? decoded : Array(decoded.prefix(sampleCount))
        let prepared = ProcessInfo.processInfo.systemUptime
        let reused = context != nil && loadedURL == model && loadedVariant == variant && loadedBackend == backend
        let loadingStart = ProcessInfo.processInfo.systemUptime
        if !reused {
            progress(.validatingModel)
            try ModelIntegrity.verify(model, bytes: variant.specification.bytes, sha256: variant.specification.sha256, cancelled: { cancellation.isCancelled })
            unload()
            progress(.loadingModel)
            var options = whisper_context_default_params()
            options.use_gpu = backend == .metal && LabBackend.supportsMetal
            options.flash_attn = false // Use the same conventional attention path in both modes.
            BackendEvidence.shared.reset()
            whisper_log_set({ _, text, _ in
                if let text { BackendEvidence.shared.accept(String(cString: text)) }
            }, nil)
            context = model.path.withCString { whisper_init_from_file_with_params($0, options) }
            guard context != nil else { throw LabError("\(variant.name) could not be loaded. Release the model and retry.") }
            loadedURL = model
            loadedVariant = variant
            loadedBackend = backend
            backendStatus = backend == .metal && !LabBackend.supportsMetal
                ? "CPU fallback (Metal requires Apple Silicon in this build)"
                : BackendEvidence.shared.status(for: backend)
        }
        if cancellation.isCancelled { throw CancellationError() }
        guard let context else { throw LabError("Whisper model is unavailable.") }
        let loaded = ProcessInfo.processInfo.systemUptime
        let callbacks = JobCallbacks(cancellation, progress)
        let pointer = Unmanaged.passUnretained(callbacks).toOpaque()
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(max(1, min(cpuThreads, ProcessInfo.processInfo.activeProcessorCount)))
        params.token_timestamps = true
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
        let inferenceStart = ProcessInfo.processInfo.systemUptime
        let result = language.withCString { lang -> Int32 in
            params.language = lang
            return samples.withUnsafeBufferPointer { buffer in
                withExtendedLifetime(callbacks) { whisper_full(context, params, buffer.baseAddress, Int32(buffer.count)) }
            }
        }
        let inferenceEnd = ProcessInfo.processInfo.systemUptime
        if cancellation.isCancelled { unload(); throw CancellationError() }
        guard result == 0 else { unload(); throw LabError("Whisper could not finish this recording (code \(result)).") }
        let sourceAfter = try AudioSourceIdentity.capture(audio)
        guard sourceBefore == sourceAfter else {
            throw LabError("The source audio changed during analysis. Refresh and analyze again.")
        }
        let count = whisper_full_n_segments(context)
        var segments: [TranscriptSegment] = []
        var tokens: [TimedToken] = []
        for index in 0..<count {
            for tokenIndex in 0..<whisper_full_n_tokens(context, index) {
                let data = whisper_full_get_token_data(context, index, tokenIndex)
                guard data.id < whisper_token_eot(context), let raw = whisper_full_get_token_text(context, index, tokenIndex) else { continue }
                tokens.append(TimedToken(bytes: Data(bytes: raw, count: strlen(raw)), start: Double(data.t0) / 100, end: Double(data.t1) / 100))
            }
            let text = String(cString: whisper_full_get_segment_text(context, index)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            segments.append(TranscriptSegment(id: Int(index), start: Double(whisper_full_get_segment_t0(context, index)) / 100,
                end: Double(whisper_full_get_segment_t1(context, index)) / 100, text: text))
        }
        let languageID = whisper_full_lang_id(context)
        let detected = whisper_lang_str(languageID).map { String(cString: $0) } ?? "unknown"
        return LabTranscript(variant: variant, scope: scope, sourceIdentity: sourceBefore, tokens: tokens, cpuThreads: Int(params.n_threads), segments: segments, detectedLanguage: detected,
            audioSeconds: Double(samples.count) / AudioDecoder.sampleRate,
            elapsedSeconds: ProcessInfo.processInfo.systemUptime - start, reusedModel: reused,
            requestedBackend: backend, backendStatus: backendStatus,
            preparationSeconds: prepared - start, modelLoadSeconds: reused ? 0 : loaded - loadingStart,
            transcriptionSeconds: inferenceEnd - inferenceStart)
    }
}
