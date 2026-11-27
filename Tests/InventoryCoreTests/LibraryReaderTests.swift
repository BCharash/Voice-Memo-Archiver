import CSQLite
import Foundation
import XCTest
@testable import InventoryCore

final class LibraryReaderTests: XCTestCase {
    private let schema = """
        CREATE TABLE ZCLOUDRECORDING (
            Z_PK INTEGER PRIMARY KEY, ZUNIQUEID TEXT, ZENCRYPTEDTITLE TEXT,
            ZCUSTOMLABELFORSORTING TEXT, ZDATE REAL, ZDURATION REAL,
            ZLOCALDURATION REAL, ZPATH TEXT
        );
        """

    func testInventoryAccountsForMalformedAndMissingRows() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("""
                INSERT INTO ZCLOUDRECORDING VALUES
                (1, '12345678-1234-1234-1234-123456789abc', 'Current', 'Older', 0, 5, 5, 'missing.m4a'),
                (2, NULL, NULL, 'Fallback', 'invalid', 'invalid', NULL, '../outside.m4a'),
                (3, NULL, NULL, NULL, NULL, NULL, NULL, NULL);
                """, on: database)
            let inventory = try await Inventory.scan(LibraryReader(root: root))
            let entries = inventory.entries.sorted { $0.recording.row < $1.recording.row }
            XCTAssertEqual(entries.count, 3)
            let first = try XCTUnwrap(entries.first)
            XCTAssertEqual(first.recording.title, "Current")
            XCTAssertEqual(first.recording.date, Date(timeIntervalSinceReferenceDate: 0))
            XCTAssertEqual(first.issues, ["Source file missing"])
            let second = try XCTUnwrap(entries.dropFirst().first)
            XCTAssertEqual(second.recording.title, "Fallback")
            XCTAssertNil(second.recording.expectedDuration)
            XCTAssertTrue(second.issues.contains("Unsafe relative path."))
            XCTAssertTrue(entries.last?.issues.contains("Missing or invalid source path") == true)
        }
    }

    func testReadsCommittedWALRows() async throws {
        try await withDatabase { root, database in
            try execute("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;", on: database)
            try execute(schema, on: database)
            try execute("INSERT INTO ZCLOUDRECORDING (Z_PK) VALUES (42);", on: database)
            XCTAssertEqual(try LibraryReader(root: root).snapshot().map(\.row), [42])
        }
    }

    func testRejectsUnknownSchemaAndSymlink() async throws {
        try await withDatabase { root, database in
            try execute("CREATE TABLE Unexpected (id INTEGER);", on: database)
            let reader = LibraryReader(root: root)
            XCTAssertThrowsError(try reader.snapshot()) {
                XCTAssertTrue($0.localizedDescription.contains("schema"))
            }
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent("link.m4a"),
                withDestinationURL: root.appendingPathComponent("CloudRecordings.db")
            )
            XCTAssertThrowsError(try reader.sourceFile("link.m4a"))
        }
    }

    private func withDatabase(_ test: (URL, OpaquePointer) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var connection: OpaquePointer?
        let result = sqlite3_open(root.appendingPathComponent("CloudRecordings.db").path, &connection)
        defer { if let connection { sqlite3_close(connection) } }
        XCTAssertEqual(result, SQLITE_OK)
        try await test(root, XCTUnwrap(connection))
    }

    private func execute(_ sql: String, on database: OpaquePointer) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw LibraryError(String(cString: sqlite3_errmsg(database)))
        }
    }
}
