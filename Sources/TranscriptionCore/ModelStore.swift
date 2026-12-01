import CryptoKit
import Darwin
import Foundation

public struct LabError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum BaseModel {
    public static let name = "Whisper Base (multilingual)"
    public static let bytes: Int64 = 147_951_465
    public static let sha256 = "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
    public static let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin")!
}

public enum WhisperModelChoice: String, CaseIterable, Identifiable, Sendable {
    case base = "Base", small = "Small", large = "Large v3"
    public var id: String { rawValue }
    public var name: String { "Whisper " + rawValue + " (multilingual)" }
    public var transcriptModel: String { self == .large ? "large-v3" : rawValue.lowercased() }
    public var specification: ModelSpecification {
        switch self { case .base: return .whisper; case .small: return .small; case .large: return .large }
    }
    public var downloadMB: Int64 { (specification.bytes + 500_000) / 1_000_000 }
}

public struct ModelSpecification: Sendable {
    public let filename: String
    public let bytes: Int64
    public let sha256: String
    public let url: URL
    public init(filename: String, bytes: Int64, sha256: String, url: URL) {
        self.filename = filename; self.bytes = bytes; self.sha256 = sha256; self.url = url
    }
    public static let large = ModelSpecification(
        filename: "ggml-large-v3-64d182b4.bin", bytes: 3_095_033_483,
        sha256: "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3.bin")!)
    public static let small = ModelSpecification(
        filename: "ggml-small-1be3a9b2.bin", bytes: 487_601_967,
        sha256: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small.bin")!)
    public static let whisper = ModelSpecification(filename: "ggml-base-60ed5bc3.bin", bytes: BaseModel.bytes, sha256: BaseModel.sha256, url: BaseModel.url)
}
public enum SubjectModel {
    public static let name = "Qwen2.5 1.5B Instruct · Q4_K_M"
    public static let specification = ModelSpecification(
        filename: "qwen2.5-1.5b-subject-6a1a2eb6.gguf", bytes: 1_117_320_736,
        sha256: "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e",
        url: URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/91cad51170dc346986eccefdc2dd33a9da36ead9/qwen2.5-1.5b-instruct-q4_k_m.gguf")!)
}

public enum ModelIntegrity {
    public static func verify(_ url: URL, bytes: Int64, sha256: String, cancelled: () -> Bool = { false }) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        var count: Int64 = 0
        while true {
            if cancelled() { throw CancellationError() }
            let block = try file.read(upToCount: 1_048_576) ?? Data()
            if block.isEmpty { break }
            count += Int64(block.count)
            guard count <= bytes else { throw LabError("Model download is larger than expected.") }
            hash.update(data: block)
        }
        guard count == bytes,
              hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw LabError("Model size/checksum did not match. Download it again; it has not been loaded.")
        }
    }
}

public actor ModelStore {
    public static let shared = ModelStore()
    public static let small = ModelStore(specification: .small)
    public static let large = ModelStore(specification: .large)
    public static func whisper(_ choice: WhisperModelChoice) -> ModelStore {
        switch choice { case .base: return .shared; case .small: return .small; case .large: return .large }
    }
    public static let subject = ModelStore(specification: SubjectModel.specification)
    public let directory: URL
    private var downloading = false
    private let specification: ModelSpecification
    public init(directory: URL? = nil, specification: ModelSpecification = .whisper) {
        self.specification = specification
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceMemoArchiver/FilenameLab/Models", isDirectory: true)
    }
    public var modelURL: URL { directory.appendingPathComponent(specification.filename) }
    public func isAvailable() -> Bool {
        (try? modelURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(specification.bytes)
    }
    public func verifiedModel(cancelled: @Sendable () -> Bool) throws -> URL {
        try ModelIntegrity.verify(modelURL, bytes: specification.bytes, sha256: specification.sha256, cancelled: cancelled)
        return modelURL
    }
    public func download(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        guard !downloading else { throw LabError("A model download is already running.") }
        downloading = true
        defer { downloading = false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".download-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let download = ModelDownload(destination: temporary, specification: specification, progress: progress)
        try await download.run()
        try Task.checkCancellation()
        try ModelIntegrity.verify(temporary, bytes: specification.bytes, sha256: specification.sha256, cancelled: { Task.isCancelled })
        try Task.checkCancellation()
        guard rename(temporary.path, modelURL.path) == 0 else { throw LabError("Could not save the verified model.") }
    }
}

private final class ModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let specification: ModelSpecification
    let progress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var cancelled = false
    private var finished = false
    init(destination: URL, specification: ModelSpecification, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destination = destination; self.specification = specification; self.progress = progress
    }
    func run() async throws {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if cancelled {
                    lock.unlock(); continuation.resume(throwing: CancellationError()); return
                }
                self.continuation = continuation
                // No cookies, credential store, GitHub login or app audio in this request.
                let config = URLSessionConfiguration.ephemeral
                config.urlCredentialStorage = nil
                config.httpCookieStorage = nil
                config.timeoutIntervalForRequest = 60
                let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                self.session = session
                let task = session.downloadTask(with: specification.url)
                lock.unlock()
                task.resume()
            }
        }, onCancel: { self.cancel() })
    }
    private func cancel() {
        lock.lock(); cancelled = true; let session = session; lock.unlock()
        session?.invalidateAndCancel()
    }
    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let continuation = continuation; self.continuation = nil
        let session = session; self.session = nil
        lock.unlock()
        continuation?.resume(with: result)
        session?.finishTasksAndInvalidate()
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, specification.bytes)
        if totalBytesWritten > specification.bytes { session.invalidateAndCancel() }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            finish(.failure(LabError("Model server did not return a download. Try again later."))); return
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch { finish(.failure(error)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            lock.lock(); let cancelled = cancelled; lock.unlock()
            finish(.failure(cancelled ? CancellationError() : error))
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
}
