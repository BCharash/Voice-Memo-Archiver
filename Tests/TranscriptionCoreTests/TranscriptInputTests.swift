import XCTest
@testable import TranscriptionCore

final class TranscriptInputTests: XCTestCase {
    func testOneFullTranscriptSuppliesFourDistinctInputs() {
        let text = "Dream. Wednesday June twenty third. Hidden rooms opened behind the kitchen. A garden stretched beyond the house. Later we visited the school."
        let tokens = [TimedToken(text: " Hidden rooms", start: 5, end: 15), TimedToken(text: " opened", start: 15, end: 20), TimedToken(text: " behind the kitchen.", start: 20, end: 29), TimedToken(text: " A garden", start: 29, end: 31), TimedToken(text: " stretched beyond the house.", start: 31, end: 40)]
        let sources = TranscriptInputs.sources(text: text, tokens: tokens, audioSeconds: 60)
        XCTAssertEqual(sources.count, 4)
        XCTAssertEqual(sources[.sentences], "Hidden rooms opened behind the kitchen.")
        XCTAssertEqual(sources[.twoSentences], "Hidden rooms opened behind the kitchen. A garden stretched beyond the house.")
        XCTAssertEqual(sources[.thirtySeconds], "Hidden rooms opened behind the kitchen.")
        XCTAssertEqual(sources[.full], text)
        XCTAssertFalse(sources[.thirtySeconds]!.contains("garden"))
    }
    func testBoundaryDoesNotIncludePartialSubwordOrUntimedLaterText() {
        let tokens = [TimedToken(text: " Safe", start: 28, end: 29), TimedToken(text: " cross", start: 29, end: 29.8), TimedToken(text: "ing", start: 29.8, end: 30.2), TimedToken(text: " later", start: 31, end: 32)]
        XCTAssertEqual(TranscriptInputs.prefix(tokens), "Safe")
        XCTAssertEqual(TranscriptInputs.prefix([TimedToken(text: " bad", start: -1, end: -1)]), "")
    }
    func testShortRecordingUsesCompleteTextAndHandlesSplitUTF8() {
        let short = TranscriptInputs.sources(text: "A silver bird appeared.", tokens: [], audioSeconds: 12)
        XCTAssertEqual(short[.thirtySeconds], short[.full])
        let bytes = Array(" café".utf8)
        let tokens = [TimedToken(bytes: Data(bytes.dropLast()), start: 1, end: 2), TimedToken(bytes: Data(bytes.suffix(1)), start: 2, end: 3)]
        XCTAssertEqual(TranscriptInputs.prefix(tokens), "café")
    }
    func testCachedSourceIdentityChangesWhenAudioIsReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("before".utf8).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try AudioSourceIdentity.capture(root)
        XCTAssertEqual(original, try AudioSourceIdentity.capture(root))
        try Data("after and changed".utf8).write(to: root, options: .atomic)
        XCTAssertNotEqual(original, try AudioSourceIdentity.capture(root))
    }
    func testTrimmedFirstSentenceRetainsRecordingCategory() {
        let answer = SubjectAnswer(subject: "Hidden rooms in childhood home", quote: "hidden rooms", uncertain: false)
        let suggestion = SubjectPrompt.suggestion(answer, method: .sentences, source: "Hidden rooms in childhood home.", originalTitle: "New Recording", categoryHint: "Dream")
        XCTAssertTrue(suggestion.filename!.hasPrefix("Dream — "))
    }
}
