import CSQLite
import Darwin
import Foundation

public enum RecordingStatus: String {
    case active = "Active"
    case recentlyDeleted = "Recently Deleted"
    case unknown = "Unknown"
}

public struct Recording {
    public let row: Int64
    public let id: UUID?
    public let title: String?
    public let titleSource: String?
    public let date: Date?
    public let expectedDuration: Double?
    public let localDuration: Double?
    public let relativePath: String?
    public let status: RecordingStatus
    public var folderID: Int64? = nil
}

public struct LibraryError: LocalizedError {
    public let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

public struct LibraryReader {
    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings")
    }

    public let root: URL

    public init(root: URL = LibraryReader.defaultRoot) {
        self.root = root
    }

    private func withDatabase<T>(_ relativePath: String = "CloudRecordings.db", _ body: (OpaquePointer) throws -> T) throws -> T {
        let database: URL
        do {
            database = try sourceFile(relativePath)
            // Inspect the header without changing the journal or opening SQLite.
            let handle = try FileHandle(forReadingFrom: database)
            defer { try? handle.close() }
            let header = try handle.read(upToCount: 100) ?? Data()
            guard header.count == 100,
                  header.prefix(16) == Data("SQLite format 3\0".utf8) else {
                throw LibraryError("\(relativePath) has an unsupported SQLite header.")
            }
            if header[18] == 2 || header[19] == 2 {
                _ = try sourceFile(relativePath + "-wal")
                _ = try sourceFile(relativePath + "-shm")
            }
        } catch {
            throw LibraryError("Cannot read the Voice Memos database or its required WAL files. "
                + "Check that Voice Memos is open and that the launching app has Full Disk Access. "
                + error.localizedDescription)
        }

        var connection: OpaquePointer?
        let opened = sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READONLY, nil)
        defer { if let connection { sqlite3_close(connection) } }
        guard opened == SQLITE_OK, let connection else {
            throw LibraryError("Cannot open \(relativePath) read-only (SQLite code \(opened)).")
        }
        sqlite3_busy_timeout(connection, 1000)

        return try body(connection)
    }

    public func snapshot() throws -> [Recording] {
        try readSnapshot(deletionCandidatesOnly: false)
    }

    /// Local review only: these rows have a nonzero numeric ZEVICTIONDATE.
    /// This is a candidate predicate, not a confirmed deletion or export rule.
    public func deletionCandidates() throws -> [Recording] {
        try readSnapshot(deletionCandidatesOnly: true)
    }

    private func readSnapshot(deletionCandidatesOnly: Bool) throws -> [Recording] {
        try withDatabase { connection in
            // Missing status columns must not silently classify every row as active.
            var schema: OpaquePointer?
            guard sqlite3_prepare_v2(connection, "PRAGMA table_info(ZCLOUDRECORDING)", -1, &schema, nil) == SQLITE_OK else {
                throw LibraryError("Cannot inspect recording status schema.")
            }
            defer { sqlite3_finalize(schema) }
            var hasEvictionDate = false
            var hasFolder = false
            var schemaResult = sqlite3_step(schema)
            while schemaResult == SQLITE_ROW {
                if text(schema!, 1) == "ZEVICTIONDATE" { hasEvictionDate = true }
                if text(schema!, 1) == "ZFOLDER" { hasFolder = true }
                schemaResult = sqlite3_step(schema)
            }
            guard schemaResult == SQLITE_DONE else { throw LibraryError("Cannot inspect recording status schema.") }
            let statusColumn = hasEvictionDate ? "ZEVICTIONDATE" : "NULL"
            // A single SELECT holds one consistent read snapshot until finalized.
            var statement: OpaquePointer?
            let query = """
                SELECT Z_PK, ZUNIQUEID, ZENCRYPTEDTITLE, ZCUSTOMLABELFORSORTING,
                       ZDATE, ZDURATION, ZLOCALDURATION, ZPATH, \(statusColumn), \(hasFolder ? "ZFOLDER" : "NULL")
                FROM ZCLOUDRECORDING
                """ + (deletionCandidatesOnly
                    ? " WHERE typeof(ZEVICTIONDATE) IN ('integer','real') AND ZEVICTIONDATE != 0 ORDER BY ZDATE DESC, Z_PK"
                    : "")
            let prepared = sqlite3_prepare_v2(connection, query, -1, &statement, nil)
            defer { sqlite3_finalize(statement) }
            guard prepared == SQLITE_OK, let statement else {
                throw LibraryError("Cannot query the supported Voice Memos schema: \(String(cString: sqlite3_errmsg(connection)))")
            }

            var recordings: [Recording] = []
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                let title = text(statement, 2)
                let fallback = text(statement, 3)
                let epoch = number(statement, 4).flatMap { abs($0) < 10_000_000_000 ? $0 : nil }
                recordings.append(Recording(
                    row: sqlite3_column_int64(statement, 0),
                    id: text(statement, 1).flatMap { UUID(uuidString: $0) },
                    title: title ?? fallback,
                    titleSource: title != nil ? "ZENCRYPTEDTITLE" : fallback.map { _ in "ZCUSTOMLABELFORSORTING" },
                    date: epoch.map { Date(timeIntervalSinceReferenceDate: $0) },
                    expectedDuration: number(statement, 5),
                    localDuration: number(statement, 6),
                    relativePath: text(statement, 7),
                    status: !hasEvictionDate ? .unknown
                        : sqlite3_column_type(statement, 8) == SQLITE_NULL ? .active
                        : number(statement, 8).map { $0 != 0 ? RecordingStatus.recentlyDeleted : .unknown } ?? .unknown,
                    folderID: sqlite3_column_type(statement, 9) == SQLITE_INTEGER ? sqlite3_column_int64(statement, 9) : nil
                ))
                result = sqlite3_step(statement)
            }
            guard result == SQLITE_DONE else {
                throw LibraryError("Inventory interrupted: \(String(cString: sqlite3_errmsg(connection)))")
            }
            return recordings
        }
    }

    public func folderNames() throws -> [Int64: String] {
        try withDatabase { connection in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(connection, "SELECT Z_PK, ZENCRYPTEDNAME FROM ZFOLDER", -1, &statement, nil) == SQLITE_OK else {
                sqlite3_finalize(statement)
                return [:] // Older/unknown schemas still permit browsing by year.
            }
            defer { sqlite3_finalize(statement) }
            guard let statement else { return [:] }
            var names: [Int64: String] = [:]
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                let id = sqlite3_column_int64(statement, 0)
                names[id] = text(statement, 1) ?? "Folder \(id)"
                result = sqlite3_step(statement)
            }
            guard result == SQLITE_DONE else { throw LibraryError("Cannot read source folders.") }
            return names
        }
    }

    /// Counts raw status values without assigning undocumented Apple meanings.
    /// No recording titles, UUIDs, paths or user folder names are returned.
    public func statusDiagnostics() throws -> [String] {
        var report = try statusDiagnostics(database: "CloudRecordings.db")
        let alternate = "EncryptedCloudRecordings/EncryptedCloudRecordings.db"
        do {
            // Distinguish a genuinely absent alternate from denied or unsafe access.
            _ = try sourceFile(alternate)
        } catch let error as POSIXError where error.code == .ENOENT {
            report.append("Database: \(alternate): absent")
            return report
        } catch {
            report.append("Database: \(alternate): unavailable; \(error.localizedDescription)")
            return report
        }
        do {
            report.append(contentsOf: try statusDiagnostics(database: alternate))
        } catch {
            // Keep the main database result visible if the alternate cannot be read.
            report.append("Database: \(alternate): unavailable; \(error.localizedDescription)")
        }
        return report
    }

    private func statusDiagnostics(database: String) throws -> [String] {
        try withDatabase(database) { connection in
            func rows(_ sql: String) throws -> [[String]] {
                var statement: OpaquePointer?
                let prepared = sqlite3_prepare_v2(connection, sql, -1, &statement, nil)
                defer { sqlite3_finalize(statement) }
                guard prepared == SQLITE_OK, let statement else {
                    throw LibraryError("Cannot prepare status diagnostic (SQLite code \(prepared)).")
                }
                var output: [[String]] = []
                var result = sqlite3_step(statement)
                while result == SQLITE_ROW {
                    output.append((0..<sqlite3_column_count(statement)).map { index in
                        if sqlite3_column_type(statement, index) == SQLITE_NULL { return "NULL" }
                        return sqlite3_column_text(statement, index).map { String(cString: $0) } ?? "?"
                    })
                    result = sqlite3_step(statement)
                }
                guard result == SQLITE_DONE else {
                    throw LibraryError("Status diagnostic interrupted (SQLite code \(result)).")
                }
                return output
            }
            // Keep all grouped counts in the same read transaction.
            guard sqlite3_exec(connection, "BEGIN", nil, nil, nil) == SQLITE_OK else {
                throw LibraryError("Cannot start status diagnostic read transaction.")
            }
            defer { sqlite3_exec(connection, "ROLLBACK", nil, nil, nil) }
            var report = ["Voice Memos status diagnostic", "Raw status values; mapping verified only on the user's current Mac library.", "Database: \(database)"]
            for table in ["ZCLOUDRECORDING", "ZRECORDING", "ZFOLDER"] {
                let columns = try rows("PRAGMA table_info(\(table))").map { $0[1] }
                guard !columns.isEmpty else {
                    report.append("\(table): absent")
                    continue
                }
                let count = try rows("SELECT COUNT(*) FROM \(table)")[0][0]
                report.append("\(table): \(count) rows; columns: \(columns.joined(separator: ", "))")
                let candidates = table == "ZFOLDER"
                    ? ["Z_PK", "Z_ENT", "ZTYPE", "ZFOLDERTYPE", "ZFLAGS", "ZPARENT", "ZPARENTFOLDER"]
                    : ["Z_ENT", "ZFLAGS", "ZSHAREDFLAGS", "ZFOLDER", "ZPENDINGRESTORE", "ZSYNCED"]
                // Only expose numeric status fields. Unexpected text/blob values are redacted.
                for column in candidates where columns.contains(column) {
                    let value = "CASE WHEN typeof(\(column)) IN ('integer','real','null') THEN \(column) ELSE '[non-numeric]' END"
                    let groups = try rows("SELECT \(value), COUNT(*) FROM \(table) GROUP BY \(value) ORDER BY 1")
                    report.append("  \(column): " + groups.map { "\($0[0]) = \($0[1]) rows" }.joined(separator: "; "))
                }
                if table == "ZCLOUDRECORDING", columns.contains("ZEVICTIONDATE") {
                    // The field name does not establish deletion semantics. Count its
                    // presence and raw type first, without exposing recording details.
                    let state = "CASE WHEN ZEVICTIONDATE IS NULL THEN 'NULL' WHEN typeof(ZEVICTIONDATE) IN ('integer','real') AND ZEVICTIONDATE = 0 THEN 'zero' WHEN typeof(ZEVICTIONDATE) IN ('integer','real') THEN 'nonzero numeric' ELSE 'non-numeric' END"
                    let groups = try rows("SELECT \(state), COUNT(*) FROM ZCLOUDRECORDING GROUP BY 1 ORDER BY 1")
                    report.append("  ZEVICTIONDATE state: " + groups.map { "\($0[0]) = \($0[1]) rows" }.joined(separator: "; "))
                    if columns.contains("ZFLAGS") {
                        let flags = "CASE WHEN typeof(ZFLAGS) IN ('integer','null') THEN ZFLAGS ELSE '[non-numeric]' END"
                        let cross = try rows("SELECT \(state), \(flags), COUNT(*) FROM ZCLOUDRECORDING GROUP BY 1, 2 ORDER BY 1, 2")
                        report.append(contentsOf: cross.map { "  eviction=\($0[0]), flags=\($0[1]): \($0[2]) rows" })
                    }
                }
                if table == "ZFOLDER", columns.contains("Z_PK"), columns.contains("ZCOUNTOFRECORDINGS") {
                    // Report each cached folder count beside its numeric ID; never its name.
                    let safeID = "CASE WHEN typeof(Z_PK) = 'integer' THEN Z_PK ELSE '[non-numeric]' END"
                    let safeCount = "CASE WHEN typeof(ZCOUNTOFRECORDINGS) IN ('integer','real','null') THEN ZCOUNTOFRECORDINGS ELSE '[non-numeric]' END"
                    let folders = try rows("SELECT \(safeID), \(safeCount) FROM ZFOLDER ORDER BY 1")
                    report.append(contentsOf: folders.map { "  folder=\($0[0]): stored ZCOUNTOFRECORDINGS=\($0[1])" })
                }
                if columns.contains("ZFLAGS"), columns.contains("ZFOLDER") {
                    let groups = try rows("SELECT CASE WHEN typeof(ZFLAGS) IN ('integer','null') THEN ZFLAGS ELSE '[non-numeric]' END, CASE WHEN typeof(ZFOLDER) IN ('integer','null') THEN ZFOLDER ELSE '[non-numeric]' END, COUNT(*) FROM \(table) GROUP BY 1, 2 ORDER BY 1, 2")
                    report.append(contentsOf: groups.map { "  flags=\($0[0]), folder=\($0[1]): \($0[2]) rows" })
                }
            }
            return report
        }
    }

    /// Compare raw flag groups without guessing Apple's private bit meanings.
    public func flagDiagnostics() throws -> [String] {
        try withDatabase { connection in
            func query(_ sql: String) throws -> [[String]] {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
                    sqlite3_finalize(statement)
                    throw LibraryError("Cannot query flag comparison schema.")
                }
                defer { sqlite3_finalize(statement) }
                guard let statement else { throw LibraryError("Missing diagnostic statement.") }
                var result: [[String]] = []
                var step = sqlite3_step(statement)
                while step == SQLITE_ROW {
                    result.append((0..<sqlite3_column_count(statement)).map { index in
                        sqlite3_column_text(statement, index).map { String(cString: $0) } ?? "NULL"
                    })
                    step = sqlite3_step(statement)
                }
                guard step == SQLITE_DONE else { throw LibraryError("Flag comparison interrupted.") }
                return result
            }
            guard sqlite3_exec(connection, "BEGIN", nil, nil, nil) == SQLITE_OK else {
                throw LibraryError("Cannot start read-only flag comparison.")
            }
            defer { sqlite3_exec(connection, "ROLLBACK", nil, nil, nil) }
            let columns = Set(try query("PRAGMA table_info(ZCLOUDRECORDING)").map { $0[1] })
            guard columns.contains("ZFLAGS") else { throw LibraryError("ZFLAGS unavailable in this schema.") }
            let flags = "CASE WHEN typeof(ZFLAGS) = 'integer' THEN CAST(ZFLAGS AS TEXT) ELSE '[unknown flags]' END"
            var report = ["Read-only flag comparison", "Raw correlations only; export rules unchanged."]
            let groups = try query("SELECT \(flags), COUNT(*) FROM ZCLOUDRECORDING GROUP BY 1 ORDER BY 1")
            report.append(contentsOf: groups.map { "Flags \($0[0]): \($0[1]) rows" })
            for column in ["ZEVICTIONDATE", "ZSHAREDFLAGS", "ZMTLAYERMIX", "ZSILENCEREMOVERENABLED", "ZPLAYBACKRATE", "ZFOLDER", "ZAUDIOFUTURE", "ZMTAUDIOFUTURE", "ZAUDIOFUTUREUUIDS", "ZAUDIODIGEST"] {
                guard columns.contains(column) else {
                    report.append("\(column): absent")
                    continue
                }
                // Numeric fields can be compared directly. Opaque payloads and text
                // are described by type/length only; no personal contents are printed.
                let numeric = !["ZAUDIOFUTURE", "ZMTAUDIOFUTURE", "ZAUDIOFUTUREUUIDS", "ZAUDIODIGEST"].contains(column)
                let value: String
                if column == "ZEVICTIONDATE" {
                    value = "CASE WHEN ZEVICTIONDATE IS NULL THEN 'NULL (active on tested library)' WHEN typeof(ZEVICTIONDATE) IN ('integer','real') AND ZEVICTIONDATE != 0 THEN 'nonzero (Recently Deleted on tested library)' ELSE '[unknown]' END"
                } else {
                    value = "CASE WHEN \(column) IS NULL THEN 'NULL' "
                        + (numeric ? "WHEN typeof(\(column)) IN ('integer','real') THEN CAST(\(column) AS TEXT) " : "")
                        + "ELSE typeof(\(column)) || ' (' || length(\(column)) || ' units; contents omitted)' END"
                }
                let counts = try query("SELECT \(flags), \(value), COUNT(*) FROM ZCLOUDRECORDING GROUP BY 1, 2 ORDER BY 1, 2")
                report.append(contentsOf: counts.map { "\(column) | flags=\($0[0]) | \($0[1]) | \($0[2]) rows" })
            }
            return report
        }
    }

    /// Initial export supports only the observed plain, unshared recording layout.
    func confirmExportable(_ original: Recording) throws {
        guard let current = try snapshot().first(where: { $0.row == original.row }),
              current.id == original.id, current.title == original.title,
              current.date == original.date, current.relativePath == original.relativePath,
              current.expectedDuration == original.expectedDuration,
              current.localDuration == original.localDuration, current.status == .active else {
            throw LibraryError("Recording changed since inventory; run a new preview.")
        }
        let review = try exportSourceReview(row: original.row)
        guard review.blockers.isEmpty else { throw LibraryError(review.blockers.joined(separator: "; ")) }
    }

    /// Reports only numeric values or type/length, never blob contents or titles.
    public func exportSourceReview(row: Int64) throws -> ExportSourceReview {
        try withDatabase { connection in
            var statement: OpaquePointer?
            let sql = "SELECT ZFLAGS, ZSHAREDFLAGS, ZMTLAYERMIX FROM ZCLOUDRECORDING WHERE Z_PK = ?"
            guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw LibraryError("Cannot verify flags/sharing/layer fields for this schema; export excluded.")
            }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, row)
            guard sqlite3_step(statement) == SQLITE_ROW, let statement else {
                throw LibraryError("Recording row not found.")
            }
            let names = ["ZFLAGS", "ZSHAREDFLAGS", "ZMTLAYERMIX"]
            var fields: [String] = []
            var blockers: [String] = []
            for index in 0..<3 {
                let column = Int32(index)
                let type = sqlite3_column_type(statement, column)
                let description: String
                switch type {
                case SQLITE_NULL: description = "NULL"
                case SQLITE_INTEGER: description = "integer \(sqlite3_column_int64(statement, column))"
                case SQLITE_FLOAT: description = "real \(sqlite3_column_double(statement, column))"
                case SQLITE_BLOB: description = "blob (\(sqlite3_column_bytes(statement, column)) bytes; contents omitted)"
                default: description = "text (contents omitted)"
                }
                fields.append("\(names[index]): \(description)")
                let accepted = index == 0
                    ? type == SQLITE_INTEGER && (sqlite3_column_int64(statement, column) == 4
                        || sqlite3_column_int64(statement, column) == 1540)
                    : type == SQLITE_NULL || number(statement, column) == 0
                if !accepted { blockers.append("\(names[index]) has an unverified value: \(description); export excluded") }
            }
            return ExportSourceReview(rawFlags: sqlite3_column_type(statement, 0) == SQLITE_INTEGER ? sqlite3_column_int64(statement, 0) : nil, fields: fields, blockers: blockers)
        }
    }

    public func playbackURL(for recording: Recording) throws -> URL {
        guard let path = recording.relativePath else { throw LibraryError("Recording has no local audio path.") }
        let url = try sourceFile(path)
        guard url.pathExtension.lowercased() == "m4a" else { throw LibraryError("Unsupported playback format.") }
        return url
    }

    func sourceFile(_ relativePath: String) throws -> URL {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !relativePath.contains("\0") else {
            throw LibraryError("Unsafe relative path.")
        }

        var url = root.resolvingSymlinksInPath()
        for (index, component) in components.enumerated() {
            url.appendPathComponent(String(component))
            var status = stat()
            guard lstat(url.path, &status) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let type = status.st_mode & mode_t(S_IFMT)
            guard type != mode_t(S_IFLNK) else {
                throw LibraryError("Symbolic link in source path.")
            }
            if index == components.count - 1 {
                guard type == mode_t(S_IFREG) else {
                    throw LibraryError("Source is not a regular file.")
                }
            } else if type != mode_t(S_IFDIR) {
                throw LibraryError("Source path component is not a directory.")
            }
        }
        return url
    }

    private func text(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) == SQLITE_TEXT,
              let bytes = sqlite3_column_text(statement, index),
              let value = String(bytes: UnsafeBufferPointer(
                  start: bytes, count: Int(sqlite3_column_bytes(statement, index))
              ), encoding: .utf8),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private func number(_ statement: OpaquePointer, _ index: Int32) -> Double? {
        let type = sqlite3_column_type(statement, index)
        guard type == SQLITE_INTEGER || type == SQLITE_FLOAT else { return nil }
        let value = sqlite3_column_double(statement, index)
        return value.isFinite ? value : nil
    }
}

public struct ExportSourceReview {
    public var warnings: [String] {
        rawFlags == 1540 ? ["ZFLAGS=1540 meaning remains unknown; accepted for byte-preserving archive after one verified copy and user playback comparison. Other recordings with this value are not individually playback-validated."] : []
    }
    public let rawFlags: Int64?
    public let fields: [String]
    public let blockers: [String]
}
