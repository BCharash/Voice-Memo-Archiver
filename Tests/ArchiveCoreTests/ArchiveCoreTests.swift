import XCTest

@testable import ArchiveCore

final class ArchiveCoreTests: XCTestCase {
  func testMemoraNamesAndIdentity() throws {
    let id = UUID()
    let archive = UUID()
    let doc = MemoraTranscript(
      audioName: "Dream — Old house.m4a", archiveID: archive,
      identity: ArchiveIdentity(id: id, method: RecordingIdentity.prefixMethod), model: "small",
      date: nil, duration: 62, audioHash: "abc", body: "Dream. The house was by the river.")
    XCTAssertEqual(doc.filename, "Dream — Old house - small.txt")
    let read = try MemoraTranscript.parse(doc.text)
    XCTAssertEqual(read.identity.id, id)
    XCTAssertEqual(read.archiveID, archive)
    XCTAssertEqual(read.body, doc.body)
    XCTAssertEqual(read.duration, 62)
  }
  func testPrefixIdentity() {
    let data = Data([
      82, 73, 70, 70, 16, 0, 0, 0, 87, 65, 86, 69, 100, 97, 116, 97, 4, 0, 0, 0, 1, 0, 2, 0,
    ])
    XCTAssertEqual(
      RecordingIdentity.prefixID(size: 24, prefix: data).uuidString.lowercased(),
      "d18267b5-d12c-89d8-a442-cf8a876931b9")
  }
  func testOverlap() {
    XCTAssertEqual(
      ArchiveTranscriber.join("I was in the old house.", "the old house. Then I woke up."),
      "I was in the old house.\nThen I woke up.")
  }
  func testRenameAndRecovery() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let data = Data("audio fixture".utf8)
    let id = ArchiveIdentity(id: UUID(), method: nil)
    try SafeFiles.writeNew(data, to: ScopedFile(path: "Old.m4a"), roots: [root])
    var archive = SavedArchive(
      root: root, audio: [], documents: [], archiveID: UUID(), warnings: [], pendingRenames: [])
    let item = SavedAudio(name: "Old.m4a", identity: id, date: nil, duration: 12, issue: nil)
    let doc = MemoraTranscript(
      audioName: item.name, archiveID: archive.archiveID, identity: id, model: "base", date: nil,
      duration: 12, audioHash: SafeFiles.hash(data), body: "Leave this body untouched.")
    archive.documents = [try archive.save(doc)]
    let plan = try ArchiveRenamePlan.prepare(archive: archive, item: item, name: "Dream — New.m4a")
    // Simulate process stopping immediately after the audio move.
    try SafeFiles.move(
      ScopedFile(path: item.name), to: ScopedFile(path: plan.audio.new), roots: [root])
    try ArchiveRenamePlan.load(root: root, folder: plan.folder).apply(root: root)
    XCTAssertEqual(try SafeFiles.read(ScopedFile(path: plan.audio.new), roots: [root]), data)
    let renamed = try MemoraTranscript.parse(
      String(
        decoding: SafeFiles.read(ScopedFile(path: plan.documents[0].new), roots: [root]),
        as: UTF8.self))
    XCTAssertEqual(renamed.identity.id, id.id)
    XCTAssertEqual(renamed.body, doc.body)
    XCTAssertFalse(SafeFiles.exists(ScopedFile(path: plan.documents[0].old), roots: [root]))
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: root.appendingPathComponent(plan.folder).path))
  }
}
