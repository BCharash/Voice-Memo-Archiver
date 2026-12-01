import XCTest
@testable import TranscriptionCore

final class WhisperChoiceTests: XCTestCase {
    func testBaseAndSmallHaveIndependentVerifiedCaches() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let base = ModelStore(directory: root, specification: WhisperModelChoice.base.specification)
        let small = ModelStore(directory: root, specification: WhisperModelChoice.small.specification)
        let baseURL = await base.modelURL, smallURL = await small.modelURL
        XCTAssertNotEqual(baseURL, smallURL)
        XCTAssertEqual(WhisperModelChoice.base.specification.sha256, BaseModel.sha256)
        XCTAssertEqual(WhisperModelChoice.small.specification.bytes, 487_601_967)
        XCTAssertEqual(WhisperModelChoice.small.downloadMB, 488)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
    func testSmallInferenceReuseAndSwitchBackToBase() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let small = env["VOICE_MEMO_TEST_SMALL_MODEL"], let base = env["VOICE_MEMO_TEST_MODEL"], let audio = env["VOICE_MEMO_TEST_AUDIO"] else {
            throw XCTSkip("Set public Base/Small/audio fixtures to qualify actual model switching.")
        }
        let engine = WhisperEngine(), clip = URL(fileURLWithPath: audio)
        let first = try await engine.transcribe(audio: clip, model: URL(fileURLWithPath: small), variant: .small, cancellation: LabCancellation())
        XCTAssertEqual(first.variant, .small)
        XCTAssertFalse(first.reusedModel)
        XCTAssertTrue(first.text.lowercased().contains("country"), first.text)
        XCTAssertFalse(first.tokens.isEmpty)
        let second = try await engine.transcribe(audio: clip, model: URL(fileURLWithPath: small), variant: .small, cancellation: LabCancellation())
        XCTAssertTrue(second.reusedModel)
        XCTAssertEqual(second.modelLoadSeconds, 0)
        do {
            _ = try await engine.transcribe(audio: clip, model: URL(fileURLWithPath: small), variant: .base, cancellation: LabCancellation())
            XCTFail("A Small file must never be accepted as Base or reuse the wrong context")
        } catch { XCTAssertTrue(error is LabError) }
        let switched = try await engine.transcribe(audio: clip, model: URL(fileURLWithPath: base), variant: .base, cancellation: LabCancellation())
        XCTAssertEqual(switched.variant, .base)
        XCTAssertFalse(switched.reusedModel)
        XCTAssertTrue(switched.text.lowercased().contains("country"))
        print("Small qualification: cold total \(first.elapsedSeconds)s; resident inference \(second.transcriptionSeconds)s; \(first.audioSeconds)s public audio; CPU.")
        await engine.unload()
    }
    func testLargeCannotAcceptBaseWeights() async throws {
        let env=ProcessInfo.processInfo.environment
        guard let base=env["VOICE_MEMO_TEST_MODEL"],let audio=env["VOICE_MEMO_TEST_AUDIO"] else{throw XCTSkip("Provide public model/audio fixtures.")}
        do {
            _ = try await WhisperEngine().transcribe(audio:URL(fileURLWithPath:audio),model:URL(fileURLWithPath:base),variant:.large,cancellation:LabCancellation())
            XCTFail("Large must verify its own weights rather than silently using Base")
        } catch {XCTAssertTrue(error is LabError)}
    }

}
