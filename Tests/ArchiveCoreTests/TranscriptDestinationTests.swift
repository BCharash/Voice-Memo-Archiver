import XCTest

@testable import ArchiveCore

final class TranscriptDestinationTests: XCTestCase {
  func testAlternateDestinationAndAuthorizedRename() async throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = parent.appendingPathComponent("Audio")
    let output = parent.appendingPathComponent("Text")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: parent) }
    let identity = ArchiveIdentity(id: UUID(), method: nil)
    let data = Data("fixture audio".utf8)
    try SafeFiles.writeNew(data, to: ScopedFile(path: "Old.m4a"), roots: [root])
    let item = SavedAudio(name: "Old.m4a", identity: identity, date: nil, duration: 12, issue: nil)
    var archive = SavedArchive(
      root: root, audio: [item], documents: [], archiveID: UUID(), warnings: [], pendingRenames: [])
    let transcript = MemoraTranscript(
      audioName: item.name, archiveID: archive.archiveID, identity: identity, model: "large-v3",
      date: nil, duration: 12, audioHash: SafeFiles.hash(data),
      body: "Keep the original transcript.")
    let saved = try archive.save(transcript, destination: output)
    archive.documents = [saved]
    XCTAssertTrue(try archive.completed(item,model:"large-v3",destination:output))
    XCTAssertFalse(try archive.completed(item,model:"large-v3"),"A result in another folder must not suppress saving to the newly selected destination")
    XCTAssertEqual(saved.root?.path, output.resolvingSymlinksInPath().path)
    let text = String(
      decoding: try SafeFiles.read(ScopedFile(path: saved.path), roots: [saved.root!]),
      as: UTF8.self)
    XCTAssertTrue(text.contains("Audio Relative Path: ../Audio/Old.m4a"))
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: root.appendingPathComponent("transcription").path))
    let reopened = try await SavedArchive.scan(root, transcriptDestination: output)
    XCTAssertEqual(reopened.documents.count, 1)
    XCTAssertEqual(reopened.archiveID, archive.archiveID)
    let plan = try ArchiveRenamePlan.prepare(archive: archive, item: item, name: "Dream — New.m4a")
    XCTAssertThrowsError(
      try plan.apply(root: root),
      "A recovery plan cannot grant access to an arbitrary external folder")
    XCTAssertTrue(SafeFiles.exists(ScopedFile(path: item.name), roots: [root]))
    try plan.apply(root: root, authorizedTranscriptRoots: [output])
    let renamed = String(
      decoding: try SafeFiles.read(ScopedFile(path: plan.documents[0].new), roots: [output]),
      as: UTF8.self)
    XCTAssertTrue(renamed.contains("Audio Relative Path: ../Audio/Dream — New.m4a"))
    XCTAssertTrue(renamed.contains(transcript.body))
    XCTAssertEqual(try MemoraTranscript.parse(renamed).identity.id, identity.id)
  }
}
