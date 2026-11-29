import Foundation

public enum ArchiveLayout { case yearFolders, direct }

public struct ArchivePreviewItem {
    public let row: Int64
    public let relativePath: String?
    public let bytes: Int64
    public let reasons: [String]
    public let warnings: [String]
}

/// A proposed plan only. It neither writes files nor authorizes export.
public struct ArchivePreview {
    public let items: [ArchivePreviewItem]
    public let destination: URL
    public let omittedDeleted: Int
    public let unknownDates: Int

    public static func make(entries: [InventoryEntry], year: Int, destination: URL, reader: LibraryReader, layout: ArchiveLayout = .yearFolders, filenames: [UUID: String] = [:]) throws -> ArchivePreview {
        try make(entries: entries, year: year, destination: destination, sourceRoot: reader.root,
                 confirm: { try reader.confirmExportable($0) },
                 warnings: { try reader.exportSourceReview(row: $0.row).warnings }, layout: layout, filenames: filenames)
    }

    static func make(entries: [InventoryEntry], year: Int, destination: URL, sourceRoot: URL,
                     confirm: (Recording) throws -> Void = { _ in },
                     warnings: (Recording) throws -> [String] = { _ in [] }, layout: ArchiveLayout = .yearFolders, filenames: [UUID: String] = [:]) throws -> ArchivePreview {
        guard (1900...9999).contains(year), destination.isFileURL else {
            throw LibraryError("Choose a valid year and local folder destination.")
        }
        // Resolve the existing ancestor even when the proposed leaf does not exist.
        func resolved(_ url: URL) -> URL {
            var ancestor = url.standardizedFileURL
            var missing: [String] = []
            while !FileManager.default.fileExists(atPath: ancestor.path), ancestor.path != "/" {
                missing.append(ancestor.lastPathComponent)
                ancestor.deleteLastPathComponent()
            }
            var result = ancestor.resolvingSymlinksInPath()
            for component in missing.reversed() { result.appendPathComponent(component) }
            return result.standardizedFileURL
        }
        let source = resolved(sourceRoot)
        let target = resolved(destination)
        func within(_ child: URL, _ parent: URL) -> Bool {
            let a = child.pathComponents.map { $0.lowercased() }
            let b = parent.pathComponents.map { $0.lowercased() }
            return a.starts(with: b)
        }
        guard !within(target, source), !within(source, target) else {
            throw LibraryError("Choose a destination separate from the Voice Memos library and its parent folders.")
        }
        let fm = FileManager.default
        var ancestor = target
        var directory: ObjCBool = false
        while !fm.fileExists(atPath: ancestor.path, isDirectory: &directory), ancestor.path != "/" {
            ancestor.deleteLastPathComponent()
        }
        guard directory.boolValue else { throw LibraryError("Destination or its existing parent is not a folder.") }
        let folder = layout == .direct ? target : target.appendingPathComponent("Voice Memos \(year)")
        guard !within(folder.resolvingSymlinksInPath(), source) else {
            throw LibraryError("Destination year folder resolves into the Voice Memos library.")
        }
        if layout == .direct, !fm.fileExists(atPath: target.path, isDirectory: &directory) || !directory.boolValue {
            throw LibraryError("Choose an existing destination folder.")
        }
        // Inspect the existing year folder without creating it. Fail on denied access.
        var existing: Set<String> = []
        if fm.fileExists(atPath: folder.path, isDirectory: &directory) {
            guard directory.boolValue else { throw LibraryError("The proposed year folder is an existing file.") }
            existing = Set(try fm.contentsOfDirectory(atPath: folder.path).map(collisionKey))
        } else if (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw LibraryError("The proposed year folder is a broken symbolic link.")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var planned: Set<String> = []
        let ordered = entries.sorted { $0.recording.row < $1.recording.row }
        var items: [ArchivePreviewItem] = []
        for entry in ordered {
            let recording = entry.recording
            guard recording.status != .recentlyDeleted,
                  let date = recording.date, calendar.component(.year, from: date) == year else { continue }
            var reasons = entry.issues
            // Same gate used immediately before and after export copying.
            var sourceWarnings: [String] = []
            do {
                try confirm(recording)
                sourceWarnings = try warnings(recording)
            }
            catch { reasons.append(error.localizedDescription) }
            if recording.status != .active { reasons.append("Unconfirmed active status") }
            var relative: String?
            if let id = recording.id {
                let name: String
                do { name = try ArchiveNaming.filename(for: recording, override: filenames[id]) }
                catch {
                    reasons.append(error.localizedDescription)
                    items.append(ArchivePreviewItem(row: recording.row, relativePath: nil, bytes: entry.bytes ?? 0, reasons: reasons, warnings: sourceWarnings))
                    continue
                }
                if let draft = filenames[id], name != draft {
                    sourceWarnings.append("Filename adjusted for safe saving: \(name)")
                }
                relative = (layout == .direct ? "" : "Voice Memos \(year)/") + name
                let key = collisionKey(name)
                if existing.contains(key) { reasons.append("Destination name already exists; preserve existing file") }
                if !planned.insert(key).inserted { reasons.append("Duplicate planned destination") }
            } else {
                reasons.append("Cannot name file without database UUID")
            }
            if entry.bytes == nil || entry.audioDuration == nil { reasons.append("Audio validation incomplete") }
            items.append(ArchivePreviewItem(row: recording.row, relativePath: relative, bytes: entry.bytes ?? 0, reasons: reasons, warnings: sourceWarnings))
        }
        return ArchivePreview(items: items, destination: target,
            omittedDeleted: entries.filter { $0.recording.status == .recentlyDeleted }.count,
            unknownDates: entries.filter { $0.recording.date == nil && $0.recording.status != .recentlyDeleted }.count)
    }

    private static func collisionKey(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
    }

    static func safeTitle(_ title: String, byteLimit: Int = 160) -> String {
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:<>\"|?*"))
        let cleaned = String(String.UnicodeScalarView(title.unicodeScalars.map { forbidden.contains($0) ? UnicodeScalar(95)! : $0 }))
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        // Bound UTF-8 bytes, leaving room for the full UUID and extension on common filesystems.
        var result = ""
        for character in trimmed {
            guard result.utf8.count + String(character).utf8.count <= byteLimit else { break }
            result.append(character)
        }
        if result.isEmpty { result = "Recording" }
        let stem = result.split(separator: ".").first.map(String.init)?.uppercased() ?? ""
        if ["CON", "PRN", "AUX", "NUL"].contains(stem) || (1...9).contains(where: { stem == "COM\($0)" || stem == "LPT\($0)" }) {
            result = "_" + result
        }
        return result
    }
}

public struct YearArchivePreview {
    public let year: Int
    public let plan: ArchivePreview
}

public struct AllYearsArchivePreview {
    public let years: [YearArchivePreview]
    public let unassigned: [ArchivePreviewItem]
    public let omittedDeleted: Int
    public var items: [ArchivePreviewItem] { years.flatMap { $0.plan.items } + unassigned }

    public static func make(entries: [InventoryEntry], destination: URL, reader: LibraryReader, layout: ArchiveLayout = .yearFolders, filenames: [UUID: String] = [:]) throws -> AllYearsArchivePreview {
        try make(entries: entries, destination: destination, sourceRoot: reader.root,
                 confirm: { try reader.confirmExportable($0) },
                 warnings: { try reader.exportSourceReview(row: $0.row).warnings }, layout: layout, filenames: filenames)
    }

    static func make(entries: [InventoryEntry], destination: URL, sourceRoot: URL,
                     confirm: (Recording) throws -> Void = { _ in },
                     warnings: (Recording) throws -> [String] = { _ in [] }, layout: ArchiveLayout = .yearFolders, filenames: [UUID: String] = [:]) throws -> AllYearsArchivePreview {
        // Validate destination even for an empty library or entirely undated rows.
        _ = try ArchivePreview.make(entries: [], year: 2001, destination: destination, sourceRoot: sourceRoot, layout: layout)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let nonDeleted = entries.filter { $0.recording.status != .recentlyDeleted }
        let grouped = Dictionary(grouping: nonDeleted) { entry in
            entry.recording.date.map { calendar.component(.year, from: $0) }
        }
        var years: [YearArchivePreview] = []
        var unassigned: [ArchivePreviewItem] = []
        for year in grouped.keys.sorted(by: { ($0 ?? Int.max) < ($1 ?? Int.max) }) {
            let group = grouped[year, default: []]
            if let year, (1900...9999).contains(year) {
                let plan = try ArchivePreview.make(entries: group, year: year, destination: destination,
                    sourceRoot: sourceRoot, confirm: confirm, warnings: warnings, layout: layout, filenames: filenames)
                years.append(YearArchivePreview(year: year, plan: plan))
            } else {
                unassigned.append(contentsOf: group.map { entry in
                    ArchivePreviewItem(row: entry.recording.row, relativePath: nil, bytes: entry.bytes ?? 0,
                        reasons: entry.issues + ["Missing or unsupported UTC year; cannot assign archive folder"], warnings: [])
                })
            }
        }
        if layout == .direct {
            let groupedPaths = Dictionary(grouping: years.flatMap { $0.plan.items }.filter { $0.relativePath != nil }) {
                $0.relativePath!.precomposedStringWithCanonicalMapping.lowercased()
            }
            let collisions = Set(groupedPaths.filter { $0.value.count > 1 }.map(\.key))
            years = years.map { year in
                let items = year.plan.items.map { item -> ArchivePreviewItem in
                    guard let path = item.relativePath,
                          collisions.contains(path.precomposedStringWithCanonicalMapping.lowercased()) else { return item }
                    return ArchivePreviewItem(row: item.row, relativePath: path, bytes: item.bytes,
                        reasons: item.reasons + ["Duplicate planned destination across selected recordings"], warnings: item.warnings)
                }
                return YearArchivePreview(year: year.year, plan: ArchivePreview(items: items,
                    destination: year.plan.destination, omittedDeleted: year.plan.omittedDeleted, unknownDates: year.plan.unknownDates))
            }
        }
        return AllYearsArchivePreview(years: years, unassigned: unassigned,
            omittedDeleted: entries.count - nonDeleted.count)
    }
}
