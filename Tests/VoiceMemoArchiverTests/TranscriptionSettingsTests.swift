import XCTest

@testable import ArchiveCore
@testable import TranscriptionCore
@testable import VoiceMemoArchiver

final class TranscriptionSettingsTests: XCTestCase {
  @MainActor
  func testSettingsRestoreAndSelectionIsIndependentFromHighlight() {
    let suite = "VMA-tests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = ArchiveWorkspace(defaults: defaults)
    model.choice = .large
    model.language = "pt"
    model.threads = 2
    model.suggest = false
    let folder = URL(
      fileURLWithPath: "/private/tmp/Selected Transcript Destination", isDirectory: true)
    model.customTranscriptDestination = folder
    let restored = ArchiveWorkspace(defaults: defaults)
    XCTAssertEqual(restored.choice, .large)
    XCTAssertEqual(restored.language, "pt")
    XCTAssertEqual(restored.threads, 2)
    XCTAssertFalse(restored.suggest)
    XCTAssertEqual(restored.transcriptDestination, folder)
    let identity = ArchiveIdentity(id: UUID(), method: nil)
    let audio = SavedAudio(
      name: "Dream.m4a", identity: identity, date: nil, duration: 12, issue: nil)
    restored.archive = SavedArchive(
      root: folder, audio: [audio], documents: [], archiveID: UUID(), warnings: [],
      pendingRenames: [])
    restored.select(audio.name)
    XCTAssertTrue(
      restored.checked.isEmpty, "Highlighting for listening must not select a transcription batch")
    restored.selectAll(true)
    XCTAssertEqual(restored.checked, [audio.name])
    restored.selectAll(false)
    XCTAssertTrue(restored.checked.isEmpty)
  }
  func testLargeUsesOfficialPinnedWeightsAndMemoraModelName() async {
    let spec = WhisperModelChoice.large.specification
    XCTAssertEqual(spec.bytes, 3_095_033_483)
    XCTAssertEqual(spec.sha256, "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2")
    XCTAssertEqual(WhisperModelChoice.large.transcriptModel, "large-v3")
    let large = await ModelStore.large.modelURL
    let small = await ModelStore.small.modelURL
    XCTAssertNotEqual(large, small)
  }
}
