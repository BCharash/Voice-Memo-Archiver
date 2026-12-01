import XCTest

@testable import InventoryCore
@testable import VoiceMemoArchiver

final class AutomaticArchivePlanTests: XCTestCase {
  @MainActor
  func testSelectionPreparesPlanAutomaticallyAndClearingCancelsIt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let source = root.appendingPathComponent("Source")
    let output = root.appendingPathComponent("Output")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = ArchiveModel(reader: LibraryReader(root: source))
    let recording = Recording(
      row: 1, id: UUID(), title: "Dream", titleSource: "fixture", date: Date(),
      expectedDuration: 12, localDuration: 12, relativePath: "fixture.m4a", status: .active)
    model.entries = [
      InventoryEntry(recording: recording, bytes: 100, audioDuration: 12, issues: [])
    ]
    model.parent = output
    model.toggle(1, true)
    XCTAssertTrue(model.preparing)
    for _ in 0..<100 where model.preparing { try await Task.sleep(nanoseconds: 20_000_000) }
    XCTAssertEqual(
      model.plan?.items.count, 1, "The user should never have to click Preview Selected")
    XCTAssertFalse(
      model.plan!.items[0].reasons.isEmpty,
      "Live preparation must retain source checks, even when the fixture database is absent")
    model.filenameDrafts[recording.id!] = "Dream — New.m4a"
    model.invalidate()
    model.toggle(1, false)
    try await Task.sleep(nanoseconds: 350_000_000)
    XCTAssertNil(model.plan)
    XCTAssertFalse(model.preparing)
  }
}
