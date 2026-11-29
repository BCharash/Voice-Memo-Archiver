import Foundation
import XCTest
@testable import InventoryCore

final class ArchiveNamingTests: XCTestCase {
    func testDefaultFilenameStartsWithCurrentTitleWithoutUUID() throws {
        let record = recording(1)
        let name = try ArchiveNaming.filename(for: record)
        XCTAssertEqual(name, "Original title.m4a")
        XCTAssertFalse(name.contains(record.id!.uuidString.lowercased()))
        try withDestination { destination, source in
            let plan = try AllYearsArchivePreview.make(entries: [entry(record)], destination: destination, sourceRoot: source, layout: .direct)
            XCTAssertEqual(plan.items.first?.relativePath, "Original title.m4a")
        }
    }

    func testDuplicateCurrentTitlesAreExcludedWithoutAddingUUIDs() throws {
        try withDestination { destination, source in
            let a = recording(1)
            let b = recording(2)
            let plan = try AllYearsArchivePreview.make(entries: [entry(a), entry(b)], destination: destination, sourceRoot: source, layout: .direct)
            XCTAssertEqual(plan.items.map(\.relativePath), ["Original title.m4a", "Original title.m4a"])
            XCTAssertTrue(plan.items.allSatisfy { !$0.reasons.isEmpty })
        }
    }

    func testCustomNameIsIndependentOfOriginalAndKeepsM4AExtension() throws {
        let record = recording(1)
        XCTAssertEqual(try ArchiveNaming.filename(for: record, override: "Evening reflection.m4a"), "Evening reflection.m4a")
        XCTAssertEqual(try ArchiveNaming.filename(for: record, override: "Evening reflection"), "Evening reflection.m4a")
        XCTAssertEqual(record.title, "Original title")
        XCTAssertThrowsError(try ArchiveNaming.filename(for: record, override: " .m4a "))
        XCTAssertThrowsError(try ArchiveNaming.filename(for: record, override: "   "))
        let sanitized = try ArchiveNaming.filename(for: record, override: "../hello/world\n")
        XCTAssertFalse(sanitized.contains("/"))
        XCTAssertFalse(sanitized.contains("\n"))
        XCTAssertTrue(try ArchiveNaming.filename(for: record, override: "CON.m4a").hasPrefix("_CON"))
        XCTAssertLessThanOrEqual(try ArchiveNaming.filename(for: record, override: String(repeating: "海", count: 200)).utf8.count, 245)
    }

    func testDirectPreviewDetectsCrossYearCaseAndUnicodeCollisions() throws {
        try withDestination { destination, source in
            let a = recording(1, date: Date(timeIntervalSince1970: 1_680_000_000))
            let b = recording(2)
            let plan = try AllYearsArchivePreview.make(entries: [entry(a), entry(b)], destination: destination,
                sourceRoot: source, layout: .direct, filenames: [a.id!: "Café.m4a", b.id!: "CAFE\u{301}.m4a"])
            XCTAssertEqual(plan.items.count, 2)
            XCTAssertTrue(plan.items.allSatisfy { $0.reasons.contains("Duplicate planned destination across selected recordings") })
        }
    }

    func testExistingCustomNameIsExcludedAndSanitizedNameIsVisible() throws {
        try withDestination { destination, source in
            let a = recording(1)
            try Data("keep".utf8).write(to: destination.appendingPathComponent("Chosen.m4a"))
            let plan = try AllYearsArchivePreview.make(entries: [entry(a)], destination: destination,
                sourceRoot: source, layout: .direct, filenames: [a.id!: "chosen.m4a"])
            XCTAssertTrue(plan.items[0].reasons.contains("Destination name already exists; preserve existing file"))
            let adjusted = try AllYearsArchivePreview.make(entries: [entry(a)], destination: destination,
                sourceRoot: source, layout: .direct, filenames: [a.id!: "Some/name"])
            XCTAssertEqual(adjusted.items[0].relativePath, "Some_name.m4a")
            XCTAssertFalse(adjusted.items[0].warnings.isEmpty)
        }
    }

    func testRefreshFollowsUUIDRatherThanReusedRowNumbers() {
        let original = recording(1)
        let unrelated = recording(1, id: UUID())
        let moved = recording(42, id: original.id!)
        let deleted = recording(50, id: original.id!, status: .recentlyDeleted)
        XCTAssertEqual(LibrarySelection.refreshed(previous: [entry(original)], checked: [1], current: [entry(unrelated), entry(moved), entry(deleted)]), [42])
    }

    func testDraftMappingLoadsAcrossStoreInstancesAndResets() {
        // A unique test domain never changes the app's real filename drafts.
        let suite = "VoiceMemoArchiverTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let store = FilenameDraftStore(defaults: defaults)
        store.save([id: "My draft.m4a"])
        XCTAssertEqual(FilenameDraftStore(defaults: UserDefaults(suiteName: suite)!).load(), [id: "My draft.m4a"])
        store.save([:])
        XCTAssertTrue(store.load().isEmpty)
    }

    private func recording(_ row: Int64, id: UUID? = nil, date: Date = Date(timeIntervalSince1970: 1_720_000_000), status: RecordingStatus = .active) -> Recording {
        Recording(row: row, id: id ?? UUID(), title: "Original title", titleSource: "fixture", date: date,
            expectedDuration: 10, localDuration: 10, relativePath: "test.m4a", status: status)
    }
    private func entry(_ recording: Recording) -> InventoryEntry {
        InventoryEntry(recording: recording, bytes: 10, audioDuration: 10, issues: [])
    }
    private func withDestination(_ test: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(destination, root.appendingPathComponent("source"))
    }
}
