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
            XCTAssertEqual(first.issues, ["Unknown recording status", "Source file missing"])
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
            XCTAssertTrue(report.contains("mapping verified only"))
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
            let all = try reader.snapshot().sorted { $0.row < $1.row }
            XCTAssertEqual(all.map(\.status), [.active, .unknown, .recentlyDeleted, .recentlyDeleted, .unknown])
        }
    }

    func testDeletionReviewFailsWhenFieldIsAbsent() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("INSERT INTO ZCLOUDRECORDING (Z_PK) VALUES (1);", on: database)
            let reader = LibraryReader(root: root)
            XCTAssertThrowsError(try reader.deletionCandidates())
            XCTAssertEqual(try reader.snapshot().first?.status, .unknown)
        }
    }

    func testExportGateRejectsChangedAndUnsupportedRows() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("""
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZEVICTIONDATE REAL;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZFLAGS INTEGER;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZSHAREDFLAGS INTEGER;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZMTLAYERMIX BLOB;
                INSERT INTO ZCLOUDRECORDING (Z_PK, ZUNIQUEID, ZENCRYPTEDTITLE, ZDATE, ZDURATION, ZLOCALDURATION, ZPATH, ZFLAGS)
                VALUES (1, '12345678-1234-1234-1234-123456789abc', 'Fixture', 0, 10, 10, 'test.m4a', 4);
                """, on: database)
            let reader = LibraryReader(root: root)
            let original = try XCTUnwrap(reader.snapshot().first)
            XCTAssertNoThrow(try reader.confirmExportable(original))
            let entry = InventoryEntry(recording: original, bytes: 100, audioDuration: 10, issues: [])
            let target = root.deletingLastPathComponent().appendingPathComponent("preview-" + UUID().uuidString)
            let passing = try ArchivePreview.make(entries: [entry], year: 2001, destination: target, reader: reader)
            XCTAssertTrue(passing.items[0].reasons.isEmpty)
            try execute("UPDATE ZCLOUDRECORDING SET ZMTLAYERMIX = X'01';", on: database)
            XCTAssertThrowsError(try reader.confirmExportable(original))
            let review = try reader.exportSourceReview(row: 1)
            XCTAssertEqual(review.fields, ["ZFLAGS: integer 4", "ZSHAREDFLAGS: NULL", "ZMTLAYERMIX: blob (1 bytes; contents omitted)"])
            XCTAssertEqual(review.blockers.count, 1)
            let blocked = try ArchivePreview.make(entries: [entry], year: 2001, destination: target, reader: reader)
            XCTAssertEqual(blocked.items[0].reasons, review.blockers)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            XCTAssertThrowsError(try reader.exportSourceReview(row: 999))

            try execute("UPDATE ZCLOUDRECORDING SET ZMTLAYERMIX = NULL, ZSHAREDFLAGS = 1;", on: database)
            XCTAssertThrowsError(try reader.confirmExportable(original))
            try execute("UPDATE ZCLOUDRECORDING SET ZSHAREDFLAGS = 0, ZFLAGS = 1540;", on: database)
            XCTAssertNoThrow(try reader.confirmExportable(original))
            XCTAssertFalse(try reader.exportSourceReview(row: original.row).warnings.isEmpty)
            let warnedPlan = try ArchivePreview.make(entries: [entry], year: 2001, destination: target, reader: reader)
            XCTAssertTrue(warnedPlan.items[0].reasons.isEmpty)
            XCTAssertFalse(warnedPlan.items[0].warnings.isEmpty)
            try execute("UPDATE ZCLOUDRECORDING SET ZSHAREDFLAGS = 1;", on: database)
            XCTAssertThrowsError(try reader.confirmExportable(original))
            try execute("UPDATE ZCLOUDRECORDING SET ZSHAREDFLAGS = 0, ZMTLAYERMIX = X'01';", on: database)
            XCTAssertThrowsError(try reader.confirmExportable(original))
            try execute("UPDATE ZCLOUDRECORDING SET ZMTLAYERMIX = NULL, ZFLAGS = 1548;", on: database)
            XCTAssertThrowsError(try reader.confirmExportable(original))

            try execute("UPDATE ZCLOUDRECORDING SET ZFLAGS = 4, ZEVICTIONDATE = 123;", on: database)
            XCTAssertThrowsError(try reader.confirmExportable(original))
        }
    }

    func testFlagComparisonRedactsContentsAndKeepsGroupsDistinct() async throws {
        try await withDatabase { root, database in
            try execute("""
                CREATE TABLE ZCLOUDRECORDING (ZFLAGS INTEGER, ZEVICTIONDATE REAL,
                    ZSILENCEREMOVERENABLED INTEGER, ZAUDIOFUTURE BLOB, ZSHAREDFLAGS INTEGER);
                INSERT INTO ZCLOUDRECORDING VALUES
                    (4, NULL, 0, NULL, NULL), (1540, NULL, 1, X'0102', 0),
                    (1540, 12345, 1, X'0102', 0), (1548, NULL, 0, 'private-content', 'private-share');
                """, on: database)
            let report = try LibraryReader(root: root).flagDiagnostics().joined(separator: "\n")
            XCTAssertTrue(report.contains("Flags 1540: 2 rows"))
            XCTAssertTrue(report.contains("ZSILENCEREMOVERENABLED | flags=1540 | 1 | 2 rows"))
            XCTAssertTrue(report.contains("ZAUDIOFUTURE | flags=1540 | blob (2 units; contents omitted) | 2 rows"))
            XCTAssertTrue(report.contains("ZMTLAYERMIX: absent"))
            XCTAssertFalse(report.contains("private-content"))
            XCTAssertFalse(report.contains("private-share"))
            XCTAssertFalse(report.contains("12345"))
        }
    }

    func testNormalFlag1540ExportRecordsWarning() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("""
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZEVICTIONDATE REAL;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZFLAGS INTEGER;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZSHAREDFLAGS INTEGER;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZMTLAYERMIX BLOB;
                INSERT INTO ZCLOUDRECORDING (Z_PK, ZUNIQUEID, ZENCRYPTEDTITLE, ZDATE, ZDURATION, ZLOCALDURATION, ZPATH, ZFLAGS)
                VALUES (1189, '12345678-1234-1234-1234-123456789abc', 'Test', 0, 10, 10, 'test.m4a', 1540);
                """, on: database)
            let bytes = Data("Synthetic copy fixture".utf8)
            try bytes.write(to: root.appendingPathComponent("test.m4a"))
            let reader = LibraryReader(root: root)
            let record = try XCTUnwrap(reader.snapshot().first)
            let entry = InventoryEntry(recording: record, bytes: Int64(bytes.count), audioDuration: 10, issues: [])
            let target = root.deletingLastPathComponent().appendingPathComponent("test-archive-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: target) }
            let plan = try ArchivePreview.make(entries: [entry], year: 2001, destination: target, reader: reader)
            let result = try FileExporter.export(plan, entries: [entry], year: 2001, reader: reader)
            let output = try XCTUnwrap(result.receipt.entries.first)
            XCTAssertEqual(output.result, "verified")
            XCTAssertTrue(output.warnings?.first?.contains("ZFLAGS=1540") == true)
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(try XCTUnwrap(output.relativePath))), bytes)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let saved = try decoder.decode(ExportReceipt.self, from: Data(contentsOf: target.appendingPathComponent("voice-memos-export-receipt.json")))
            XCTAssertEqual(saved.entries.first?.warnings, output.warnings)
            XCTAssertNoThrow(try reader.confirmExportable(record))
            XCTAssertThrowsError(try FileExporter.testCopyFlag1540Row(999, entries: [entry], destination: target, reader: reader))
            let multiTarget = target.appendingPathExtension("selection")
            defer { try? FileManager.default.removeItem(at: multiTarget) }
            let reviewed = try AllYearsArchivePreview.make(entries: [entry], destination: multiTarget, reader: reader)
            let selected = try FileExporter.exportSelection(reviewed, entries: [entry], destination: multiTarget, reader: reader)
            XCTAssertEqual(selected.receipt.schemaVersion, 2)
            XCTAssertEqual(selected.receipt.entries.first?.result, "verified")
            let directTarget = target.appendingPathExtension("direct")
            try FileManager.default.createDirectory(at: directTarget, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directTarget) }
            let flat = try AllYearsArchivePreview.make(entries: [entry], destination: directTarget, reader: reader, layout: .direct)
            let flatResult = try FileExporter.exportSelection(flat, entries: [entry], destination: directTarget, reader: reader, layout: .direct)
            XCTAssertEqual(flatResult.receipt.entries.first?.result, "verified")
            XCTAssertTrue(flatResult.receipt.entries.first?.warnings?.first?.contains("1540") == true)
            let filenames = try FileManager.default.contentsOfDirectory(atPath: directTarget.path)
            XCTAssertEqual(filenames.count, 1)
            XCTAssertTrue(filenames[0].hasSuffix(".m4a"))
            let namedTarget = target.appendingPathExtension("named")
            try FileManager.default.createDirectory(at: namedTarget, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: namedTarget) }
            let names = [record.id!: "Custom exported name.m4a"]
            let named = try AllYearsArchivePreview.make(entries: [entry], destination: namedTarget, reader: reader, layout: .direct, filenames: names)
            XCTAssertThrowsError(try FileExporter.exportSelection(named, entries: [entry], destination: namedTarget, reader: reader, layout: .direct))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: namedTarget.path).isEmpty)
            let namedResult = try FileExporter.exportSelection(named, entries: [entry], destination: namedTarget, reader: reader, layout: .direct, filenames: names)
            XCTAssertEqual(namedResult.receipt.entries.first?.relativePath, "Custom exported name.m4a")
            XCTAssertEqual(namedResult.receipt.entries.first?.title, "Test")
            XCTAssertEqual(try Data(contentsOf: namedTarget.appendingPathComponent("Custom exported name.m4a")), bytes)
            XCTAssertEqual(try reader.snapshot().first?.title, "Test")


            let staleTarget = target.appendingPathExtension("stale")
            let stale = try AllYearsArchivePreview.make(entries: [entry], destination: staleTarget, reader: reader)
            try execute("UPDATE ZCLOUDRECORDING SET ZFLAGS = 1548;", on: database)
            XCTAssertThrowsError(try FileExporter.exportSelection(stale, entries: [entry], destination: staleTarget, reader: reader))
            XCTAssertFalse(FileManager.default.fileExists(atPath: staleTarget.path))

        }
    }

    func testFolderNamesAndMembershipAreReadWithoutChangingStatus() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("""
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZFOLDER INTEGER;
                ALTER TABLE ZCLOUDRECORDING ADD COLUMN ZEVICTIONDATE REAL;
                INSERT INTO ZCLOUDRECORDING (Z_PK, ZFOLDER) VALUES (1, 7);
                CREATE TABLE ZFOLDER (Z_PK INTEGER, ZENCRYPTEDNAME);
                INSERT INTO ZFOLDER VALUES (7, 'Audio Log'), (8, X'00');
                """, on: database)
            let reader = LibraryReader(root: root)
            XCTAssertEqual(try reader.folderNames(), [7: "Audio Log", 8: "Folder 8"])
            XCTAssertEqual(try reader.snapshot().first?.folderID, 7)
            XCTAssertEqual(try reader.snapshot().first?.status, .active)
        }
    }

    func testPlaybackRejectsUnsafeMissingAndSymlinkPaths() async throws {
        try await withDatabase { root, database in
            try execute(schema, on: database)
            try execute("""
                INSERT INTO ZCLOUDRECORDING (Z_PK, ZPATH) VALUES
                    (1, '../outside.m4a'), (2, 'missing.m4a'), (3, 'link.m4a'), (4, 'local.m4a');
                """, on: database)
            let audio = root.appendingPathComponent("local.m4a")
            try Data("fixture".utf8).write(to: audio)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.m4a"), withDestinationURL: audio)
            let reader = LibraryReader(root: root)
            let rows = try reader.snapshot().sorted { $0.row < $1.row }
            for row in rows.prefix(3) { XCTAssertThrowsError(try reader.playbackURL(for: row)) }
            XCTAssertEqual(try reader.playbackURL(for: rows[3]), audio)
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
