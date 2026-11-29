import XCTest
@testable import TranscriptionCore

final class FilenameSuggestionTests: XCTestCase {
    func testOpeningMethodsPreserveDreamAndOmitRepeatedDateRepresentations() {
        let text = "Dream, Wednesday morning June 23rd, 2021. June twenty third. I was walking through a forest beside a river. A silver bird followed the boat."
        let results = FilenameSuggestions.make(text: text, originalTitle: "2021-06-23 Dream", scope: .opening)
        XCTAssertEqual(results.map(\.method), [.sentences, .thirtySeconds])
        for result in results {
            let name = result.filename ?? ""
            XCTAssertTrue(name.hasPrefix("Dream — "), name)
            XCTAssertTrue(name.hasSuffix(".m4a"))
            for date in ["2021", "June", "Wednesday", "23", "twenty", "third"] { XCTAssertFalse(name.localizedCaseInsensitiveContains(date), name) }
            XCTAssertFalse(name.contains("/"))
        }
        XCTAssertTrue(results[0].evidence.contains("forest"))
        XCTAssertFalse(results[0].evidence.contains("Wednesday"))
    }
    func testInterviewAndJournalisticIntroductions() {
        for (intro, category) in [("Interviewing", "Interview"), ("This is an interview", "Interview"), ("Field notes", "Field Notes"), ("Reporting", "Report"), ("Press conference", "Press Conference"), ("Oral history", "Oral History"), ("Dispatch", "Dispatch")] {
            let result = FilenameSuggestions.make(text: intro + ". Coastal erosion threatens fishing villages.", originalTitle: "New Recording", scope: .opening)
            XCTAssertTrue(result[0].filename?.hasPrefix(category + " — ") == true, "\(intro): \(String(describing: result[0].filename))")
        }
    }
    func testSourceTitleCategoryFallbackAndNoIncidentalDreamCategory() {
        let source = FilenameSuggestions.make(text: "Volunteers planted trees around the school.", originalTitle: "2020-10-03 Interview", scope: .opening)
        XCTAssertTrue(source[0].filename?.hasPrefix("Interview — ") == true)
        let incidental = FilenameSuggestions.make(text: "The researcher described a dream during laboratory testing.", originalTitle: "New Recording", scope: .opening)
        XCTAssertFalse(incidental[0].filename?.hasPrefix("Dream — ") == true)
    }
    func testFullTranscriptCanChooseLaterRecurringTopicAndDoesNotPretendToHaveThirtySecondEvidence() {
        let opening = "Dream. A silver bird flew over the river."
        let full = opening + " Hospital nurses helped patients recover. Hospital patients thanked nurses. Nurses described hospital patients returning home."
        let short = FilenameSuggestions.make(text: opening, originalTitle: "Dream", scope: .opening)
        let long = FilenameSuggestions.make(text: full, originalTitle: "Dream", scope: .full)
        XCTAssertEqual(long.map(\.method), [.full])
        XCTAssertNotEqual(short[0].filename, long[0].filename)
        XCTAssertTrue(long[0].filename?.localizedCaseInsensitiveContains("hospital") == true)
        XCTAssertTrue(long[0].filename?.hasPrefix("Dream — ") == true)
    }
    func testSilenceBoilerplateAndNumericDatesDoNotInventTitle() {
        for text in ["", "Dream. Wednesday morning June twenty third.", "2021-06-23. 23/06/2021."] {
            XCTAssertTrue(FilenameSuggestions.make(text: text, originalTitle: "Dream", scope: .opening).allSatisfy { $0.filename == nil })
        }
    }
    func testAudioScopeClampsAtExactlyThirtySecondsAndKeepsShortAudio() {
        XCTAssertEqual(LabScope.opening.sampleCount(available: 60 * 16_000, rate: 16_000), 30 * 16_000)
        XCTAssertEqual(LabScope.opening.sampleCount(available: 11 * 16_000, rate: 16_000), 11 * 16_000)
        XCTAssertEqual(LabScope.full.sampleCount(available: 60 * 16_000, rate: 16_000), 60 * 16_000)
    }
}
