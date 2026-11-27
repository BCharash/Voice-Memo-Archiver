import AVFoundation
import Foundation

public struct InventoryEntry {
    public let recording: Recording
    public let bytes: Int64?
    public let audioDuration: Double?
    public let issues: [String]
}

public struct Inventory {
    public static let eligibility = "Status uses ZEVICTIONDATE, verified against this Mac library. Active status alone does not establish export eligibility; shared/layered support remains unverified."
    public let entries: [InventoryEntry]

    public static func scan(_ reader: LibraryReader) async throws -> Inventory {
        let recordings = try reader.snapshot()
        let identities = Dictionary(grouping: recordings.compactMap(\.id), by: { $0 })
        var entries: [InventoryEntry] = []
        for recording in recordings {
            try Task.checkCancellation()
            var issues: [String] = []
            if recording.status == .unknown { issues.append("Unknown recording status") }
            if let id = recording.id {
                if identities[id, default: []].count > 1 { issues.append("Duplicate database UUID") }
            } else {
                issues.append("Missing or invalid database UUID")
            }
            if recording.title == nil { issues.append("Missing database title") }
            if recording.date == nil { issues.append("Missing or invalid recording date") }
            if let expected = recording.expectedDuration, expected > 0 {
                if let local = recording.localDuration, local > 0 {
                    if abs(expected - local) > 1 {
                        issues.append("Expected and database local durations differ by more than 1 s")
                    }
                } else {
                    issues.append("Missing or invalid database local duration")
                }
            } else {
                issues.append("Missing or invalid expected duration")
            }

            var bytes: Int64?
            var duration: Double?
            if let path = recording.relativePath {
                do {
                    let url = try reader.sourceFile(path)
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    bytes = size.map { Int64($0) }
                    guard url.pathExtension.lowercased() == "m4a" else {
                        throw LibraryError("Unsupported source format")
                    }
                    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                    let tracks = try await asset.loadTracks(withMediaType: .audio)
                    guard !tracks.isEmpty else { throw LibraryError("No audio tracks") }
                    let time = try await asset.load(.duration)
                    let seconds = time.seconds
                    guard seconds.isFinite, seconds > 0 else { throw LibraryError("Invalid audio duration") }
                    duration = seconds
                    if let expected = recording.expectedDuration, expected > 0, abs(expected - seconds) > 1 {
                        issues.append("Expected and measured audio durations differ by more than 1 s")
                    }
                } catch {
                    try Task.checkCancellation()
                    issues.append(issue(for: error))
                }
            } else {
                issues.append("Missing or invalid source path")
            }
            entries.append(InventoryEntry(recording: recording, bytes: bytes, audioDuration: duration, issues: issues))
        }
        return Inventory(entries: entries)
    }

    private static func issue(for error: Error) -> String {
        if let libraryError = error as? LibraryError { return libraryError.localizedDescription }
        if let posix = error as? POSIXError {
            switch posix.code {
            case .ENOENT: return "Source file missing"
            case .EACCES, .EPERM: return "Source file access denied"
            default: break
            }
        }
        let underlying = error as NSError
        if underlying.domain == NSCocoaErrorDomain {
            switch underlying.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return "Source file missing"
            case NSFileReadNoPermissionError: return "Source file access denied"
            default: break
            }
        }
        // System messages can contain private filenames and paths.
        return "Cannot inspect source audio (\(underlying.domain) \(underlying.code))"
    }
}
