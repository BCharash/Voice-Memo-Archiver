import Foundation
import XCTest
@testable import InventoryCore

final class ArchivePreviewTests: XCTestCase {
    func testPreviewAccountsForDeletedIncompleteAndExistingWithoutWrites() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("archive")
        let entries = [entry(1), entry(2, status: .recentlyDeleted), entry(3, issues: ["Incomplete audio"])]
        let plan = try ArchivePreview.make(entries: entries, year: 2024, destination: destination, sourceRoot: source)
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertEqual(plan.omittedDeleted, 1)
        XCTAssertEqual(plan.items.filter { $0.reasons.isEmpty }.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        let relative = try XCTUnwrap(plan.items.first?.relativePath)
        let output = destination.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("preserve".utf8).write(to: output)
        let second = try ArchivePreview.make(entries: entries, year: 2024, destination: destination, sourceRoot: source)
        XCTAssertTrue(second.items[0].reasons.contains("Destination name already exists; preserve existing file"))
        XCTAssertEqual(try Data(contentsOf: output), Data("preserve".utf8))
    }

    func testSafeNamesAndDuplicateIdentityConflict() throws {
        let source = URL(fileURLWithPath: "/private/tmp/preview-source")
        let destination = URL(fileURLWithPath: "/private/tmp/preview-destination-" + UUID().uuidString)
        let plan = try ArchivePreview.make(entries: [entry(1, title: "../A/B\n"), entry(1, title: "../A/B\n")], year: 2024, destination: destination, sourceRoot: source)
        let path = try XCTUnwrap(plan.items.first?.relativePath)
        XCTAssertEqual(path.split(separator: "/").count, 2)
        XCTAssertFalse(path.contains("\n"))
        XCTAssertTrue(plan.items[1].reasons.contains("Duplicate planned destination"))
        XCTAssertThrowsError(try ArchivePreview.make(entries: [], year: 2024, destination: source.appendingPathComponent("archive"), sourceRoot: source))
        XCTAssertThrowsError(try ArchivePreview.make(entries: [], year: 2024, destination: source.deletingLastPathComponent(), sourceRoot: source))
    }

    func testAllYearsAccountsForEveryRowAndGroupsByUTC() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("archive")
        let date = ISO8601DateFormatter()
        let entries = [
            entry(1, date: date.date(from: "2023-12-31T23:59:59Z")),
            entry(2, date: date.date(from: "2024-01-01T00:00:00Z")),
            entry(3, date: nil), entry(4, status: .recentlyDeleted),
            entry(5, status: .unknown)
        ]
        let all = try AllYearsArchivePreview.make(entries: entries, destination: destination, sourceRoot: root.appendingPathComponent("source"), confirm: { record in
            if record.row == 2 { throw LibraryError("Unsupported flag") }
        }, warnings: { record in record.row == 1 ? ["Flag warning"] : [] })
        XCTAssertEqual(all.years.map(\.year), [2023, 2024])
        XCTAssertEqual(all.items.count + all.omittedDeleted, entries.count)
        XCTAssertEqual(Set(all.items.map(\.row)), [1, 2, 3, 5])
        XCTAssertEqual(all.unassigned.map(\.row), [3])
        XCTAssertEqual(all.items.filter { $0.reasons.isEmpty }.map(\.row), [1])
        XCTAssertEqual(all.items.first?.warnings, ["Flag warning"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    private func entry(_ row: Int64, title: String = "Test", status: RecordingStatus = .active, issues: [String] = [], date: Date? = Date(timeIntervalSince1970: 1_720_000_000)) -> InventoryEntry {
        InventoryEntry(recording: Recording(row: row,
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012lld", row)),
            title: title, titleSource: "fixture", date: date,
            expectedDuration: 10, localDuration: 10, relativePath: "test.m4a", status: status),
            bytes: 100, audioDuration: 10, issues: issues)
    }
}
