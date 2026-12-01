import CryptoKit
import Foundation
import XCTest
@testable import InventoryCore

final class FileExporterTests: XCTestCase {
    func testVerifiedCopyReceiptAndFreshDestinationRequired() throws {
        try fixture { reader, entry, target, original in
            let plan = try ArchivePreview.make(entries: [entry], year: 2024, destination: target, sourceRoot: reader.root)
            let result = try FileExporter.run(plan, entries: [entry], year: 2024,
                source: { _ in original }, confirm: { _ in })
            XCTAssertEqual(result.receipt.entries[0].result, "verified")
            let destination = target.appendingPathComponent(try XCTUnwrap(plan.items[0].relativePath))
            let data = try Data(contentsOf: original)
            XCTAssertEqual(try Data(contentsOf: destination), data)
            XCTAssertEqual(result.receipt.entries[0].sha256, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let receipt = try decoder.decode(ExportReceipt.self, from: Data(contentsOf: target.appendingPathComponent("voice-memos-export-receipt.json")))
            XCTAssertTrue(receipt.completed)
            XCTAssertEqual(receipt.entries[0].result, "verified")
            XCTAssertThrowsError(try FileExporter.run(plan, entries: [entry], year: 2024, source: { _ in original }, confirm: { _ in }))
            XCTAssertEqual(try Data(contentsOf: destination), data)
        }
    }

    func testSourceChangeFailsWithoutFinalOutput() throws {
        try fixture { reader, entry, target, original in
            let plan = try ArchivePreview.make(entries: [entry], year: 2024, destination: target, sourceRoot: reader.root)
            var confirmations = 0
            let result = try FileExporter.run(plan, entries: [entry], year: 2024, source: { _ in original }, confirm: { _ in
                confirmations += 1
                if confirmations == 2 { throw LibraryError("Simulated changed database row") }
            })
            XCTAssertEqual(result.receipt.entries[0].result, "failed")
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathComponent(try XCTUnwrap(plan.items[0].relativePath)).path))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.appendingPathComponent("Voice Memos 2024").path), [])
        }
    }

    func testNoClobberWhenFileAppearsDuringCopy() throws {
        try fixture { reader, entry, target, original in
            let plan = try ArchivePreview.make(entries: [entry], year: 2024, destination: target, sourceRoot: reader.root)
            let output = target.appendingPathComponent(try XCTUnwrap(plan.items[0].relativePath))
            var confirmations = 0
            let result = try FileExporter.run(plan, entries: [entry], year: 2024, source: { _ in original }, confirm: { _ in
                confirmations += 1
                if confirmations == 2 { try Data("existing".utf8).write(to: output) }
            })
            XCTAssertEqual(result.receipt.entries[0].result, "failed")
            XCTAssertEqual(try Data(contentsOf: output), Data("existing".utf8))
        }
    }

    func testMultipleYearsShareOneArchiveAndReceipt() throws {
        try fixture { reader, entry, target, original in
            let older = Recording(row: 2, id: UUID(), title: "Older", titleSource: "fixture",
                date: Date(timeIntervalSince1970: 1_680_000_000), expectedDuration: 10, localDuration: 10,
                relativePath: "test.m4a", status: .active)
            let olderEntry = InventoryEntry(recording: older, bytes: entry.bytes, audioDuration: 10, issues: [])
            let entries = [entry, olderEntry]
            let all = try AllYearsArchivePreview.make(entries: entries, destination: target, sourceRoot: reader.root)
            let combined = ArchivePreview(items: all.items, destination: target, omittedDeleted: 0, unknownDates: 0)
            let result = try FileExporter.run(combined, entries: entries, year: nil, source: { _ in original }, confirm: { _ in })
            XCTAssertNil(result.receipt.yearUTC)
            XCTAssertEqual(result.receipt.entries.filter { $0.result == "verified" }.count, 2)
            for item in all.items {
                let output = target.appendingPathComponent(try XCTUnwrap(item.relativePath))
                XCTAssertEqual(try Data(contentsOf: output), try Data(contentsOf: original))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("Voice Memos 2023").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent("Voice Memos 2024").path))
        }
    }

    func testDirectExportUsesChosenFolderWithoutSubfoldersOrJSON() throws {
        try fixture { reader, entry, target, original in
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let unrelated = target.appendingPathComponent("keep.txt")
            try Data("keep".utf8).write(to: unrelated)
            let all = try AllYearsArchivePreview.make(entries: [entry], destination: target, sourceRoot: reader.root, layout: .direct)
            let name = try XCTUnwrap(all.items.first?.relativePath)
            XCTAssertFalse(name.contains("/"))
            let combined = ArchivePreview(items: all.items, destination: target, omittedDeleted: 0, unknownDates: 0)
            let result = try FileExporter.run(combined, entries: [entry], year: nil, source: { _ in original }, confirm: { _ in }, directToExistingFolder: true)
            XCTAssertEqual(result.receipt.entries.first?.result, "verified")
            let birth = try target.appendingPathComponent(name).resourceValues(forKeys: [.creationDateKey]).creationDate
            XCTAssertEqual(try XCTUnwrap(birth).timeIntervalSince1970, try XCTUnwrap(entry.recording.date).timeIntervalSince1970, accuracy: 1)
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(name)), try Data(contentsOf: original))
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: target.path)), Set(["keep.txt", name]))
            XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep".utf8))
            let repeated = try AllYearsArchivePreview.make(entries: [entry], destination: target, sourceRoot: reader.root, layout: .direct)
            XCTAssertTrue(repeated.items[0].reasons.contains("Destination name already exists; preserve existing file"))
        }
    }

    func testDirectExportNeverOverwritesFileCreatedAfterPreview() throws {
        try fixture { reader, entry, target, original in
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let all = try AllYearsArchivePreview.make(entries: [entry], destination: target, sourceRoot: reader.root, layout: .direct)
            let name = try XCTUnwrap(all.items.first?.relativePath)
            let output = target.appendingPathComponent(name)
            var confirmations = 0
            let combined = ArchivePreview(items: all.items, destination: target, omittedDeleted: 0, unknownDates: 0)
            let result = try FileExporter.run(combined, entries: [entry], year: nil, source: { _ in original }, confirm: { _ in
                confirmations += 1
                if confirmations == 2 { try Data("keep existing".utf8).write(to: output) }
            }, directToExistingFolder: true)
            XCTAssertEqual(result.receipt.entries.first?.result, "failed")
            XCTAssertEqual(try Data(contentsOf: output), Data("keep existing".utf8))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [name])
        }
    }

    private func fixture(_ test: (LibraryReader, InventoryEntry, URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = source.appendingPathComponent("test.m4a")
        let data = Data(repeating: 123, count: 2_100_001)
        try data.write(to: file)
        let recording = Recording(row: 1, id: UUID(), title: "Test", titleSource: "fixture",
            date: Date(timeIntervalSince1970: 1_720_000_000), expectedDuration: 10, localDuration: 10,
            relativePath: "test.m4a", status: .active)
        let entry = InventoryEntry(recording: recording, bytes: Int64(data.count), audioDuration: 10, issues: [])
        try test(LibraryReader(root: source), entry, root.appendingPathComponent("archive"), file)
    }
}
