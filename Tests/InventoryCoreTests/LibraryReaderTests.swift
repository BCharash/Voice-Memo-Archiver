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

    func testStatusDiagnosticsCountsWithoutPrivateValues() async throws {
        try await withDatabase { root, database in
            try execute("""
                CREATE TABLE ZCLOUDRECORDING (ZFLAGS INTEGER, ZFOLDER INTEGER, ZENCRYPTEDTITLE TEXT);
                INSERT INTO ZCLOUDRECORDING VALUES (0, 1, 'Private title'), (0, 1, 'Another title'), (2, NULL, 'Secret');
                CREATE TABLE ZFOLDER (Z_PK INTEGER, ZTYPE INTEGER, ZNAME TEXT);
                INSERT INTO ZFOLDER VALUES (1, 0, 'Private folder');
                """, on: database)
            let report = try LibraryReader(root: root).statusDiagnostics().joined(separator: "\n")
            XCTAssertTrue(report.contains("ZCLOUDRECORDING: 3 rows"))
            XCTAssertTrue(report.contains("flags=0, folder=1: 2 rows"))
            XCTAssertTrue(report.contains("flags=2, folder=NULL: 1 rows"))
            XCTAssertTrue(report.contains("ZRECORDING: absent"))
            XCTAssertFalse(report.contains("Private title"))
            XCTAssertFalse(report.contains("Private folder"))
            XCTAssertEqual(sqlite3_total_changes(database), 4)
        }
    }

    func testAlternateDatabaseAndStoredFolderCounts() async throws {
        try await withDatabase { root, database in
            try execute("""
                CREATE TABLE ZCLOUDRECORDING (ZFLAGS INTEGER, ZFOLDER INTEGER);
                INSERT INTO ZCLOUDRECORDING VALUES (4, NULL);
                CREATE TABLE ZFOLDER (Z_PK INTEGER, ZCOUNTOFRECORDINGS INTEGER, ZENCRYPTEDNAME TEXT);
                INSERT INTO ZFOLDER VALUES (1, 48, 'Private folder'), (2, 1202, 'Private name');
                """, on: database)
            let alternateRoot = root.appendingPathComponent("EncryptedCloudRecordings")
            try FileManager.default.createDirectory(at: alternateRoot, withIntermediateDirectories: false)
            var alternate: OpaquePointer?
            XCTAssertEqual(sqlite3_open(alternateRoot.appendingPathComponent("EncryptedCloudRecordings.db").path, &alternate), SQLITE_OK)
            defer { if let alternate { sqlite3_close(alternate) } }
            try execute("CREATE TABLE ZCLOUDRECORDING (ZFLAGS INTEGER); INSERT INTO ZCLOUDRECORDING VALUES (4), (4);", on: XCTUnwrap(alternate))
            let report = try LibraryReader(root: root).statusDiagnostics().joined(separator: "\n")
            XCTAssertTrue(report.contains("folder=1: stored ZCOUNTOFRECORDINGS=48"))
            XCTAssertTrue(report.contains("folder=2: stored ZCOUNTOFRECORDINGS=1202"))
            XCTAssertTrue(report.contains("Database: EncryptedCloudRecordings/EncryptedCloudRecordings.db"))
            XCTAssertTrue(report.contains("ZCLOUDRECORDING: 2 rows"))
            XCTAssertFalse(report.contains("Private"))
        }
    }

    func testAbsentAndUnsafeAlternateAreReported() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            let reader = LibraryReader(root: root)
            XCTAssertTrue(try reader.statusDiagnostics().contains("Database: EncryptedCloudRecordings/EncryptedCloudRecordings.db: absent"))
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("EncryptedCloudRecordings"), withDestinationURL: root)
            let report = try reader.statusDiagnostics().joined(separator: "\n")
            XCTAssertTrue(report.contains("unavailable; Symbolic link in source path."))
            XCTAssertTrue(report.contains("ZCLOUDRECORDING: 0 rows"))
        }
    }

    func testEvictionDateDiagnosticDoesNotInferDeletion() async throws {
        try await withDatabase { root, database in
            try execute("""
                CREATE TABLE ZCLOUDRECORDING (ZEVICTIONDATE REAL, ZFLAGS INTEGER);
                INSERT INTO ZCLOUDRECORDING VALUES (NULL, 4), (0, 4), (12345, 4), (12346, 1540), ('private value', 4);
                """, on: database)
            let report = try LibraryReader(root: root).statusDiagnostics().joined(separator: "\n")
            XCTAssertTrue(report.contains("nonzero numeric = 2 rows"))
            XCTAssertTrue(report.contains("eviction=nonzero numeric, flags=4: 1 rows"))
            XCTAssertTrue(report.contains("eviction=nonzero numeric, flags=1540: 1 rows"))
            XCTAssertTrue(report.contains("NULL = 1 rows"))
            XCTAssertTrue(report.contains("zero = 1 rows"))
            XCTAssertTrue(report.contains("eligibility remains unknown"))
            XCTAssertFalse(report.contains("private value"))
            XCTAssertFalse(report.contains("12345"))
        }
    }

    func testDeletionCandidatesAreOnlyNonzeroNumericDates() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("""
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZEVICTIONDATE REAL;
                INSERT INTO ZCLOUDRECORDING (Z_PK, ZENCRYPTEDTITLE, ZDATE, ZEVICTIONDATE) VALUES
                (1, 'Active', 1, NULL), (2, 'Zero', 2, 0),
                (3, 'Older candidate', 3, 123), (4, 'Newer candidate', 4, 124),
                (5, 'Malformed', 5, 'invalid');
                """, on: database)
            let reader = LibraryReader(root: root)
            let candidates = try reader.deletionCandidates()
            XCTAssertEqual(candidates.map(\.row), [4, 3])
            XCTAssertEqual(candidates.map(\.title), ["Newer candidate", "Older candidate"])
            XCTAssertEqual(try reader.snapshot().count, 5)
        }
    }

    func testDeletionReviewFailsWhenFieldIsAbsent() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            XCTAssertThrowsError(try LibraryReader(root: root).deletionCandidates())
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
