import CSQLite
import Darwin
import Foundation

public struct Recording {
    public let row: Int64
    public let id: UUID?
    public let title: String?
    public let titleSource: String?
    public let date: Date?
    public let expectedDuration: Double?
    public let localDuration: Double?
    public let relativePath: String?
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
            // A single SELECT holds one consistent read snapshot until finalized.
            var statement: OpaquePointer?
            let query = """
                SELECT Z_PK, ZUNIQUEID, ZENCRYPTEDTITLE, ZCUSTOMLABELFORSORTING,
                       ZDATE, ZDURATION, ZLOCALDURATION, ZPATH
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
                    relativePath: text(statement, 7)
                ))
                result = sqlite3_step(statement)
            }
            guard result == SQLITE_DONE else {
                throw LibraryError("Inventory interrupted: \(String(cString: sqlite3_errmsg(connection)))")
            }
            return recordings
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
            var report = ["Voice Memos status diagnostic", "Raw values only; eligibility remains unknown.", "Database: \(database)"]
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
