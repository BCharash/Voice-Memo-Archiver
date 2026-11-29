import Foundation

public enum ArchiveNaming {
    /// Overrides are independent of Apple titles and identity. Only the output name changes.
    public static func filename(for recording: Recording, override: String? = nil) throws -> String {
        guard let id = recording.id else { throw LibraryError("Cannot name file without database UUID") }
        guard let override else {
            return ArchivePreview.safeTitle(recording.title ?? "Recording") + " -- " + id.uuidString.lowercased() + ".m4a"
        }
        var stem = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".m4a") { stem = String(stem.dropLast(4)) }
        guard !stem.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))).isEmpty else {
            throw LibraryError("Archive filename is empty; enter a name or reset to the original.")
        }
        return ArchivePreview.safeTitle(stem, byteLimit: 240) + ".m4a"
    }
}

/// App-local preferences only. No sidecar or changes to Apple recordings.
public struct FilenameDraftStore {
    private let defaults: UserDefaults
    private let key = "archiveFilenameDrafts.v1"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func load() -> [UUID: String] {
        var drafts: [UUID: String] = [:]
        for (key, value) in defaults.dictionary(forKey: key) ?? [:] {
            if let id = UUID(uuidString: key), let name = value as? String { drafts[id] = name }
        }
        return drafts
    }
    public func save(_ drafts: [UUID: String]) {
        defaults.set(Dictionary(uniqueKeysWithValues: drafts.map { ($0.key.uuidString, $0.value) }), forKey: key)
    }
}

public enum LibrarySelection {
    /// Follow database UUIDs, never reused row numbers, across a library refresh.
    public static func refreshed(previous: [InventoryEntry], checked: Set<Int64>, current: [InventoryEntry]) -> Set<Int64> {
        let ids = Set(previous.filter { checked.contains($0.recording.row) }.compactMap { $0.recording.id })
        return Set(current.filter { entry in
            entry.recording.status == .active && entry.recording.id.map { ids.contains($0) } == true
        }.map { $0.recording.row })
    }
}
