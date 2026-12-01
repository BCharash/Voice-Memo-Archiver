import Foundation

/// Filesystem identity for reuse of the current in-memory transcription snapshot.
public struct AudioSourceIdentity: Equatable, Sendable {
    public let path: String
    public let bytes: UInt64
    public let modified: Date
    public let inode: UInt64
    public static func capture(_ url: URL) throws -> AudioSourceIdentity {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let bytes = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw LabError("Cannot verify the audio file's identity.") }
        return AudioSourceIdentity(path: url.standardizedFileURL.path, bytes: bytes.uint64Value, modified: modified, inode: inode.uint64Value)
    }
}

public struct TimedToken: Sendable {
    public let bytes: Data
    public var text: String { String(decoding: bytes, as: UTF8.self) }
    public let start: Double
    public let end: Double
    public init(bytes: Data, start: Double, end: Double) { self.bytes = bytes; self.start = start; self.end = end }
    public init(text: String, start: Double, end: Double) { self.bytes = Data(text.utf8); self.start = start; self.end = end }
}
public enum TranscriptInputs {
    /// A word can contain several subword tokens. Exclude the entire word if
    /// any timed piece crosses the cutoff; never include a later whole segment.
    public static func prefix(_ tokens: [TimedToken], through cutoff: Double = 30) -> String {
        var groups: [[TimedToken]] = []
        for token in tokens {
            if groups.isEmpty || token.text.first?.isWhitespace == true { groups.append([token]) }
            else { groups[groups.count - 1].append(token) }
        }
        var result = Data()
        for group in groups {
            guard group.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end >= $0.start && $0.end <= cutoff }) else { break }
            for token in group { result.append(token.bytes) }
        }
        return String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func sources(text: String, tokens: [TimedToken], audioSeconds: Double) -> [SuggestionMethod: String] {
        // For short recordings no boundary approximation is necessary.
        let opening = audioSeconds <= 30 ? text : prefix(tokens)
        return [.sentences: SubjectPrompt.firstMeaningfulSentence(text), .twoSentences: SubjectPrompt.openingSentences(text), .thirtySeconds: opening, .full: text]
    }
}
