import JavaScriptCore
import TranscriptionCore
import XCTest

@testable import ArchiveCore

final class InteroperabilityTests: XCTestCase {
  func testMemoraActualReader() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Memora/js")
    guard
      FileManager.default.fileExists(
        atPath: repo.appendingPathComponent("transcriptMetadata.js").path)
    else { throw XCTSkip("Memora checkout is not present for cross-project qualification.") }
    let context = try XCTUnwrap(JSContext())
    var exception: String?
    context.exceptionHandler = { _, value in exception = value?.toString() }
    for name in ["transcriptMetadata.js", "combine.js"] {
      let source = try String(contentsOf: repo.appendingPathComponent(name), encoding: .utf8)
        .components(separatedBy: "\n").filter { !$0.hasPrefix("import ") }.joined(separator: "\n")
        .replacingOccurrences(of: "export ", with: "")
      context.evaluateScript(source)
    }
    let identity = ArchiveIdentity(id: UUID(), method: RecordingIdentity.prefixMethod)
    let doc = MemoraTranscript(
      audioName: "Dream — Old house.m4a", archiveID: UUID(), identity: identity, model: "small",
      date: Date(timeIntervalSince1970: 1_780_000_000), duration: 61, audioHash: "test",
      body: "A dream about a house.")
    context.setObject(doc.text, forKeyedSubscript: "nativeText" as NSString)
    context.setObject(doc.filename, forKeyedSubscript: "nativeName" as NSString)
    let parsed = try XCTUnwrap(
      context.evaluateScript("parseTranscriptFile({name:nativeName}, nativeText)"))
    XCTAssertNil(exception, exception ?? "")
    XCTAssertEqual(
      parsed.forProperty("recordingId")?.toString(), identity.id.uuidString.lowercased())
    XCTAssertEqual(parsed.forProperty("recordingFilename")?.toString(), doc.audioName)
    XCTAssertEqual(parsed.forProperty("whisperModel")?.toString(), "small")
    XCTAssertEqual(parsed.forProperty("transcript")?.toString(), doc.body)
  }
  func testNativeBatchWindowAndPersist() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let weights = env["VOICE_MEMO_TEST_MODEL"], let fixture = env["VOICE_MEMO_TEST_AUDIO"]
    else { throw XCTSkip("Provide public model/audio fixtures for native inference.") }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = URL(fileURLWithPath: fixture)
    let item = SavedAudio(
      name: original.lastPathComponent, identity: ArchiveIdentity(id: UUID(), method: nil),
      date: nil, duration: 11, issue: nil)
    try FileManager.default.copyItem(at: original, to: root.appendingPathComponent(item.name))
    let output = try await ArchiveTranscriber.transcribe(
      item, root: root, model: URL(fileURLWithPath: weights), choice: .base, language: "en",
      backend: .cpu, threads: 4, cancellation: LabCancellation()
    ) { _ in }
    XCTAssertTrue(output.text.lowercased().contains("country"), output.text)
    var archive = SavedArchive(
      root: root, audio: [item], documents: [], archiveID: UUID(), warnings: [], pendingRenames: [])
    let hash = try SafeFiles.digest(ScopedFile(path: item.name), roots: [root])
    let doc = MemoraTranscript(
      audioName: item.name, archiveID: archive.archiveID, identity: item.identity!, model: "base",
      date: nil, duration: 11, audioHash: hash, body: output.text)
    archive.documents = [try archive.save(doc)]
    XCTAssertTrue(try archive.completed(item, model: "base"))
    XCTAssertFalse(try archive.completed(item, model: "small"))
    let disk = try await SavedArchive.scan(root)
    XCTAssertEqual(disk.documents.count, 1)
    XCTAssertEqual(disk.archiveID, archive.archiveID)
    await WhisperEngine.shared.unload()
  }
  func testRenamePreservesBodyAndRejectsChange() throws {
    let doc = MemoraTranscript(
      audioName: "Old.m4a", archiveID: UUID(), identity: ArchiveIdentity(id: UUID(), method: nil),
      model: "base", date: nil, duration: 10, audioHash: "a", body: "Body.")
    let original = doc.text.replacingOccurrences(
      of: "Body.\n", with: "  Body.\n\n  Trailing space.  \n"
    ).replacingOccurrences(of: "\n", with: "\r\n")
    let renamed = try MemoraTranscript.renamedText(
      original, audioName: "New.m4a", transcriptPath: "transcription/New - base.txt", audioHash: "b"
    )
    XCTAssertTrue(renamed.hasSuffix("  Body.\r\n\r\n  Trailing space.  \r\n"))
    XCTAssertTrue(renamed.contains("Audio Relative Path: ../New.m4a\r\n"))
    XCTAssertEqual(try MemoraTranscript.parse(renamed).identity.id, doc.identity.id)
  }
}
