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

    public func snapshot() throws -> [Recording] {
        let database: URL
        do {
            database = try sourceFile("CloudRecordings.db")
            // Inspect the header without changing the journal or opening SQLite.
            let handle = try FileHandle(forReadingFrom: database)
            defer { try? handle.close() }
            let header = try handle.read(upToCount: 100) ?? Data()
            guard header.count == 100,
                  header.prefix(16) == Data("SQLite format 3\0".utf8) else {
                throw LibraryError("CloudRecordings.db has an unsupported SQLite header.")
            }
            if header[18] == 2 || header[19] == 2 {
                _ = try sourceFile("CloudRecordings.db-wal")
                _ = try sourceFile("CloudRecordings.db-shm")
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
            throw LibraryError("Cannot open CloudRecordings.db read-only (SQLite code \(opened)).")
        }
        sqlite3_busy_timeout(connection, 1000)

        // A single SELECT holds one consistent read snapshot until finalized.
        var statement: OpaquePointer?
        let query = """
            SELECT Z_PK, ZUNIQUEID, ZENCRYPTEDTITLE, ZCUSTOMLABELFORSORTING,
                   ZDATE, ZDURATION, ZLOCALDURATION, ZPATH
            FROM ZCLOUDRECORDING
            """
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
