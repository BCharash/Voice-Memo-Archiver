import TranscriptionCore
import XCTest

@testable import ArchiveCore

final class ArchiveSafetyTests: XCTestCase {
  private func fixture(_ action: (URL, SavedArchive, SavedAudio) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = ArchiveIdentity(id: UUID(), method: nil)
    let data = Data("fixture audio".utf8)
    let item = SavedAudio(name: "Old.m4a", identity: id, date: nil, duration: 12, issue: nil)
    try SafeFiles.writeNew(data, to: ScopedFile(path: item.name), roots: [root])
    var archive = SavedArchive(
      root: root, audio: [item], documents: [], archiveID: UUID(), warnings: [], pendingRenames: [])
    for model in ["base", "small"] {
      let doc = MemoraTranscript(
        audioName: item.name, archiveID: archive.archiveID, identity: id, model: model, date: nil,
        duration: 12, audioHash: SafeFiles.hash(data), body: "Original body for \(model).")
      archive.documents.append(try archive.save(doc))
    }
    try action(root, archive, item)
  }
  func testMultipleModelsCollisionAndCancel() throws {
    try fixture { root, archive, item in
      try SafeFiles.writeNew(
        Data("keep".utf8), to: ScopedFile(path: "transcription/New - base.txt"), roots: [root])
      let plan = try ArchiveRenamePlan.prepare(archive: archive, item: item, name: "New.m4a")
      XCTAssertEqual(plan.documents.count, 2)
      XCTAssertTrue(plan.documents.contains { $0.new == "transcription/New - base-2.txt" })
      try plan.cancelReview(root: root)
      XCTAssertTrue(SafeFiles.exists(ScopedFile(path: item.name), roots: [root]))
      XCTAssertFalse(
        FileManager.default.fileExists(atPath: root.appendingPathComponent(plan.folder).path))
    }
  }
  func testStaleTranscriptBlocksBeforeAudioMove() throws {
    try fixture { root, archive, item in
      let plan = try ArchiveRenamePlan.prepare(archive: archive, item: item, name: "New.m4a")
      try Data("edited after review".utf8).write(
        to: root.appendingPathComponent(plan.documents[0].old))
      XCTAssertThrowsError(try plan.apply(root: root))
      XCTAssertTrue(SafeFiles.exists(ScopedFile(path: item.name), roots: [root]))
      XCTAssertFalse(SafeFiles.exists(ScopedFile(path: "New.m4a"), roots: [root]))
    }
  }
  func testExternalIndexBlocksRenameButNotTranscription() throws {
    try fixture { root, value, item in
      var archive = value
      archive.warnings = [
        "External dependency may need rebuilding in Memora: search-embeddings.json"
      ]
      XCTAssertTrue(archive.transcriptionIssues.isEmpty)
      XCTAssertThrowsError(
        try ArchiveRenamePlan.prepare(archive: archive, item: item, name: "New.m4a"))
    }
  }
  func testSafePathsAndNoClobber() throws {
    try fixture { root, _, _ in
      XCTAssertThrowsError(
        try SafeFiles.writeNew(Data(), to: ScopedFile(path: "../outside.txt"), roots: [root]))
      XCTAssertThrowsError(
        try SafeFiles.writeNew(Data(), to: ScopedFile(path: "Old.m4a"), roots: [root]))
      let external = root.appendingPathComponent("external")
      try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(
        at: root.appendingPathComponent("link"), withDestinationURL: external)
      XCTAssertThrowsError(
        try SafeFiles.writeNew(Data(), to: ScopedFile(path: "link/out.txt"), roots: [root]))
    }
  }
  func testLongAudioBoundedWindow() async throws {
    // Sparse public silence fixture: verify window seeking without allocating a long PCM buffer.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let samples: UInt32 = 16_000 * 1801
    let bytes = samples * 2
    var header = Data("RIFF".utf8)
    func le<T: FixedWidthInteger>(_ x: T) {
      var v = x.littleEndian
      withUnsafeBytes(of: &v) { header.append(contentsOf: $0) }
    }
    le(bytes + 36)
    header.append(Data("WAVEfmt ".utf8))
    le(UInt32(16))
    le(UInt16(1))
    le(UInt16(1))
    le(UInt32(16000))
    le(UInt32(32000))
    le(UInt16(2))
    le(UInt16(16))
    header.append(Data("data".utf8))
    le(bytes)
    try header.write(to: url)
    let file = try FileHandle(forWritingTo: url)
    try file.truncate(atOffset: UInt64(bytes) + 44)
    try file.close()
    let decoded = try await AudioDecoder.samples(
      from: url, limitSeconds: 1, startSeconds: 1800, cancelled: { false })
    XCTAssertEqual(decoded.count, 16_000, accuracy: 4096)
    do {
      _ = try await AudioDecoder.samples(from: url, cancelled: { false })
      XCTFail("Lab must not silently truncate long audio")
    } catch {}
  }
}
