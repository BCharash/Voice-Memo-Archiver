import CryptoKit
import Darwin
import Foundation

public struct ExportReceipt: Codable {
    public let schemaVersion: Int
    public let yearUTC: Int?
    public let startedAt: Date
    public var completed: Bool
    public var entries: [ExportReceiptEntry]
}

public struct ExportReceiptEntry: Codable {
    public let row: Int64
    public let databaseUUID: UUID?
    public let title: String?
    public let recordingDateUTC: Date?
    public let relativePath: String?
    public var bytes: Int64?
    public var sha256: String?
    public var verifiedAt: Date?
    public var result: String
    public var reasons: [String]
    public var warnings: [String]? = nil
}

public struct ExportResult {
    public let receipt: ExportReceipt
    public let destination: URL
}

public enum FileExporter {
    /// Requires a fresh destination whose parent already exists. No existing archive is modified.
    public static func export(_ plan: ArchivePreview, entries: [InventoryEntry], year: Int,
                              reader: LibraryReader) throws -> ExportResult {
        try run(plan, entries: entries, year: year, source: { recording in
            guard let path = recording.relativePath else { throw LibraryError("Missing source path") }
            return try reader.sourceFile(path)
        }, confirm: { try reader.confirmExportable($0) },
           warningsFor: { try reader.exportSourceReview(row: $0.row).warnings })
    }

    /// Explicit one-row test only; does not alter normal preview/export policy.
    public static func testCopyFlag1540Row(_ row: Int64, entries: [InventoryEntry],
                                           destination: URL, reader: LibraryReader) throws -> ExportResult {
        let matches = entries.filter { $0.recording.row == row }
        guard matches.count == 1, let entry = matches.first,
              entry.recording.status == .active, entry.issues.isEmpty,
              let date = entry.recording.date,
              try reader.exportSourceReview(row: row).rawFlags == 1540 else {
            throw LibraryError("Test copy requires exactly one validated active recording with flags 1540.")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let year = calendar.component(.year, from: date)
        let confirm: (Recording) throws -> Void = { try reader.confirmExportable($0) }
        let plan = try ArchivePreview.make(entries: matches, year: year, destination: destination,
                                          sourceRoot: reader.root, confirm: confirm)
        let warning = "Explicit single-row test: ZFLAGS=1540 meaning remains unknown. Byte verification does not establish Voice Memos playback/edit semantics."
        return try run(plan, entries: matches, year: year, source: { recording in
            guard let path = recording.relativePath else { throw LibraryError("Missing source path") }
            return try reader.sourceFile(path)
        }, confirm: confirm, warnings: [warning])
    }

    public static func exportSelection(_ plan: AllYearsArchivePreview, entries: [InventoryEntry],
                                       destination: URL, reader: LibraryReader, layout: ArchiveLayout = .yearFolders, filenames: [UUID: String] = [:],
                                       progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) throws -> ExportResult {
        // Rebuild the selected plan immediately before writing; stale UI eligibility
        // cannot bypass the current source checks or destination boundary validation.
        let current = try AllYearsArchivePreview.make(entries: entries, destination: destination, reader: reader, layout: layout, filenames: filenames)
        guard current.items.map(\.row).sorted() == plan.items.map(\.row).sorted() else {
            throw LibraryError("Selection changed; review a new preview.")
        }
        let reviewed = Dictionary(grouping: plan.items, by: \.row)
        guard current.items.allSatisfy({ item in
            guard let matches = reviewed[item.row], matches.count == 1, let old = matches.first else { return false }
            return item.relativePath == old.relativePath && item.bytes == old.bytes
                && item.reasons.isEmpty == old.reasons.isEmpty
        }) else { throw LibraryError("Source eligibility or output plan changed; review a new preview.") }
        let canonical = try ArchivePreview.make(entries: [], year: 2001, destination: destination, reader: reader, layout: layout).destination
        let combined = ArchivePreview(items: current.items, destination: canonical,
            omittedDeleted: current.omittedDeleted, unknownDates: current.unassigned.count)
        return try run(combined, entries: entries, year: nil, source: { recording in
            guard let path = recording.relativePath else { throw LibraryError("Missing source path") }
            return try reader.sourceFile(path)
        }, confirm: { try reader.confirmExportable($0) },
           warningsFor: { try reader.exportSourceReview(row: $0.row).warnings }, progress: progress,
           directToExistingFolder: layout == .direct)
    }

    // Separate file I/O from Apple schema checks for synthetic, non-library tests.
    static func run(_ plan: ArchivePreview, entries: [InventoryEntry], year: Int?,
                    source: (Recording) throws -> URL, confirm: (Recording) throws -> Void, warnings: [String] = [], warningsFor: (Recording) throws -> [String] = { _ in [] },
                    progress: @Sendable (Int, Int) -> Void = { _, _ in }, directToExistingFolder: Bool = false) throws -> ExportResult {
        let byRow = Dictionary(grouping: entries, by: { $0.recording.row })
        guard !plan.items.filter({ $0.reasons.isEmpty }).isEmpty else {
            throw LibraryError("No copy candidates; no destination created.")
        }
        let rootFD: Int32
        if directToExistingFolder {
            rootFD = open(plan.destination.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        } else {
            let parent = plan.destination.deletingLastPathComponent()
            let parentFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard parentFD >= 0 else { throw LibraryError("Destination parent must be an existing accessible folder.") }
            defer { close(parentFD) }
            let name = plan.destination.lastPathComponent
            guard mkdirat(parentFD, name, 0o700) == 0 else {
                throw LibraryError("Export requires a fresh destination folder; existing files and folders are preserved.")
            }
            rootFD = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        }
        guard rootFD >= 0 else { throw LibraryError("Cannot open destination folder safely.") }
        defer { close(rootFD) }
        let candidateCount = plan.items.filter { $0.reasons.isEmpty }.count
        var processed = 0
        progress(0, candidateCount)
        // Direct UI exports keep their report in memory; no sidecar is written.
        func saveProgress(_ receipt: ExportReceipt) throws {
            if !directToExistingFolder { try save(receipt, rootFD: rootFD) }
        }
        var receipt = ExportReceipt(schemaVersion: year == nil ? 2 : 1, yearUTC: year, startedAt: Date(), completed: false, entries: plan.items.map { item in
            let record = byRow[item.row]?.first?.recording
            return ExportReceiptEntry(row: item.row, databaseUUID: record?.id, title: record?.title,
                recordingDateUTC: record?.date, relativePath: item.relativePath, result: item.reasons.isEmpty ? "pending" : "excluded", reasons: item.reasons, warnings: (warnings + item.warnings).isEmpty ? nil : warnings + item.warnings)
        })
        try saveProgress(receipt)
        for index in plan.items.indices where plan.items[index].reasons.isEmpty {
            try Task.checkCancellation()
            let item = plan.items[index]
            do {
                guard let matches = byRow[item.row], matches.count == 1,
                      let entry = matches.first, entry.recording.status == .active,
                      entry.issues.isEmpty, let relative = item.relativePath else {
                    throw LibraryError("Ambiguous or ineligible source row.")
                }
                let components = relative.split(separator: "/", omittingEmptySubsequences: false)
                let folderFD: Int32
                if directToExistingFolder {
                    guard components.count == 1, !relative.isEmpty, relative != ".", relative != "..", !relative.contains("\0") else {
                        throw LibraryError("Unsafe direct output filename.")
                    }
                    folderFD = dup(rootFD)
                } else {
                    guard components.count == 2,
                          components[0].hasPrefix("Voice Memos "),
                          let folderYear = Int(components[0].dropFirst("Voice Memos ".count)),
                          (1900...9999).contains(folderYear), year == nil || folderYear == year,
                          components[1] != ".", components[1] != "..", !relative.contains("\0") else {
                        throw LibraryError("Unsafe planned output path.")
                    }
                    let folder = String(components[0])
                    if mkdirat(rootFD, folder, 0o700) != 0 && errno != EEXIST {
                        throw LibraryError("Cannot create year folder.")
                    }
                    folderFD = openat(rootFD, folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                }
                guard folderFD >= 0 else { throw LibraryError("Cannot open output folder safely.") }
                defer { close(folderFD) }
                try confirm(entry.recording)
                let latestWarnings = try warningsFor(entry.recording)
                receipt.entries[index].warnings = Array(Set((receipt.entries[index].warnings ?? []) + latestWarnings)).sorted()
                let url = try source(entry.recording)
                let input = open(url.path, O_RDONLY | O_NOFOLLOW)
                guard input >= 0 else { throw LibraryError("Cannot open source read-only.") }
                defer { close(input) }
                let before = try state(input)
                guard before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), before.st_size == item.bytes else {
                    throw LibraryError("Source size or type changed since preview.")
                }
                let temporary = ".partial-" + UUID().uuidString
                let output = openat(folderFD, temporary, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
                guard output >= 0 else { throw LibraryError("Cannot create temporary copy.") }
                defer { close(output); unlinkat(folderFD, temporary, 0) }
                let copied = try digest(input, copyingTo: output)
                // Preserve the recording date outside the byte stream so an archive
                // reopened after a crash can still use Memora's date-based TXT name.
                if let date = entry.recording.date {
                    var attributes = attrlist()
                    attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
                    attributes.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
                    var creation = timespec(tv_sec: Int(date.timeIntervalSince1970), tv_nsec: 0)
                    if fsetattrlist(output, &attributes, &creation, MemoryLayout<timespec>.size, 0) != 0 {
                        receipt.entries[index].warnings = (receipt.entries[index].warnings ?? []) + ["Destination could not retain the recording creation date. Transcribe this session to preserve it in TXT metadata."]
                    }
                }
                guard fsync(output) == 0 else { throw LibraryError("Cannot flush temporary copy.") }
                guard lseek(output, 0, SEEK_SET) == 0 else { throw LibraryError("Cannot rewind destination.") }
                let checked = try digest(output)
                guard copied == checked else { throw LibraryError("Destination checksum mismatch.") }
                guard lseek(input, 0, SEEK_SET) == 0 else { throw LibraryError("Cannot rewind source.") }
                let rechecked = try digest(input)
                let after = try state(input)
                guard copied == rechecked, stable(before, after), copied.1 == item.bytes else {
                    throw LibraryError("Source changed during copy; not finalized.")
                }
                // Catch source path replacement as well as changes to the opened file.
                let currentURL = try source(entry.recording)
                var current = stat()
                guard lstat(currentURL.path, &current) == 0, stable(before, current) else {
                    throw LibraryError("Source path changed during copy.")
                }
                try confirm(entry.recording)
                receipt.entries[index].warnings = Array(Set((receipt.entries[index].warnings ?? []) + (try warningsFor(entry.recording)))).sorted()
                receipt.entries[index].sha256 = copied.0
                receipt.entries[index].bytes = copied.1
                receipt.entries[index].result = "verified-temporary"
                try saveProgress(receipt)
                guard renameatx_np(folderFD, temporary, folderFD, String(components.last!), UInt32(RENAME_EXCL)) == 0 else {
                    throw LibraryError("Cannot finalize without overwriting; existing output preserved.")
                }
                guard fsync(folderFD) == 0 else { throw LibraryError("Output finalized but folder flush failed; inspect destination.") }
                receipt.entries[index].verifiedAt = Date()
                receipt.entries[index].result = "verified"
            } catch {
                receipt.entries[index].result = "failed"
                // Keep errors local to this receipt; system messages may contain filenames.
                receipt.entries[index].reasons = [error.localizedDescription]
            }
            // Stop if recording progress fails. Earlier copies remain described by the last receipt.
            try saveProgress(receipt)
            processed += 1
            progress(processed, candidateCount)
        }
        try Task.checkCancellation()
        receipt.completed = true
        try saveProgress(receipt)
        return ExportResult(receipt: receipt, destination: plan.destination)
    }

    private static func state(_ fd: Int32) throws -> stat {
        var value = stat()
        guard fstat(fd, &value) == 0 else { throw LibraryError("Cannot inspect open file.") }
        return value
    }

    private static func stable(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
        a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }

    private static func digest(_ fd: Int32, copyingTo output: Int32? = nil) throws -> (String, Int64) {
        var hash = SHA256()
        var total: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        while true {
            try Task.checkCancellation()
            let count = read(fd, &buffer, buffer.count)
            if count == 0 { break }
            if count < 0 { if errno == EINTR { continue }; throw LibraryError("Cannot read file during verification.") }
            let data = Data(buffer.prefix(count))
            hash.update(data: data)
            total += Int64(count)
            if let output { try writeAll(data, to: output) }
        }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), total)
    }

    private static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw LibraryError("Cannot write destination (check space and permissions).") }
                offset += count
            }
        }
    }

    private static func save(_ receipt: ExportReceipt, rootFD: Int32) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(receipt)
        let temporary = ".receipt-" + UUID().uuidString
        let fd = openat(rootFD, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw LibraryError("Cannot create export receipt.") }
        defer { close(fd); unlinkat(rootFD, temporary, 0) }
        try writeAll(data, to: fd)
        guard fsync(fd) == 0, renameat(rootFD, temporary, rootFD, "voice-memos-export-receipt.json") == 0,
              fsync(rootFD) == 0 else { throw LibraryError("Cannot save export receipt; inspect partial destination before retrying.") }
    }
}
